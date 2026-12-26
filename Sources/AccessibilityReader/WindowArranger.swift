import CoreGraphics
import CoreProtocol
import Dispatch
import Foundation

public struct WindowRequest: Sendable {
    public let sessionID: UUID
    public let arrangement: WindowArrangement
    public let displayID: UInt32
    public let mayWrite: @Sendable () -> Bool

    public init(
        sessionID: UUID,
        arrangement: WindowArrangement,
        displayID: UInt32,
        mayWrite: @escaping @Sendable () -> Bool
    ) {
        self.sessionID = sessionID
        self.arrangement = arrangement
        self.displayID = displayID
        self.mayWrite = mayWrite
    }
}

public actor WindowArranger {
    private struct Target {
        let sighting: WindowSighting
        let window: WindowState
        let home: DisplayArea
        let share: Int
    }

    private struct Placed {
        let frame: CGRect
        let area: DisplayArea
    }

    private struct Before {
        let windowID: UInt32
        let frame: CGRect
        let home: DisplayArea
        let record: MovedWindow?
    }

    private struct Refusal: Error {
        let outcome: WindowArrangeOutcome
    }

    static let sheetSearchTime = Duration.seconds(1)
    static let settleTime = Duration.milliseconds(600)
    static let gapToCenter: CGFloat = 40
    static let returnSteps = 3

    let port: any WindowPort
    let displays: @Sendable () async -> [DisplayArea]
    let ledger = WindowLedger()
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.windows", qos: .userInitiated)

    public init(port: any WindowPort, displays: @escaping @Sendable () async -> [DisplayArea]) {
        self.port = port
        self.displays = displays
    }

    public func listedWindows() -> [WindowSighting] {
        let sightings = port.sightings()
        let deadline = port.now + Self.sheetSearchTime
        var frames: [Int32: [CGRect]] = [:]
        for (processID, group) in Dictionary(grouping: sightings, by: \.processID).sorted(by: { $0.key < $1.key })
            where group.count > 1 && port.now < deadline {
            frames[processID] = try? port.windows(of: processID).filter { !$0.isSheet }.map(\.frame)
        }
        return sightings.filter { sighting in
            guard let known = frames[sighting.processID], !known.isEmpty else {
                return true
            }
            return known.contains { $0.isNear(sighting.frame) }
        }
    }

    public func arrange(_ request: WindowRequest) async -> WindowArrangeOutcome {
        ledger.begin(request.arrangement, of: request.sessionID, on: request.displayID)
        var layout: PlacedLayout?
        defer { ledger.end(of: request.sessionID, layout: layout) }
        var before: [Before] = []
        do {
            let targets = try await findTargets(of: request)
            var placed: [Placed] = []
            for target in targets {
                before.append(Before(
                    windowID: target.sighting.windowID,
                    frame: target.window.frame,
                    home: target.home,
                    record: ledger[request.sessionID, target.sighting.windowID]
                ))
                try await placed.append(place(target, after: placed.last?.frame, request: request))
            }
            await port.pause(for: Self.settleTime)
            let area = try await area(of: request, in: displays())
            let frames = placed.map(\.frame)
            if !ledger.hasNewShape(request.sessionID), placed.allSatisfy({ $0.area == area }) {
                try settle(targets, frames: frames, mayWrite: request.mayWrite)
            }
            await keepReachable(before.map(\.windowID), of: request.sessionID, mayWrite: request.mayWrite)
            guard !ledger.isEnding(request.sessionID) else {
                return .displayGone
            }
            try raise(targets, mayWrite: request.mayWrite)
            layout = PlacedLayout(arrangement: request.arrangement, area: area, frames: frames)
            return .done
        } catch {
            await putBack(before, request: request)
            return error.outcome
        }
    }

    private func area(of request: WindowRequest, in areas: [DisplayArea]) throws(Refusal) -> DisplayArea {
        guard let area = areas.first(where: { $0.displayID == request.displayID }),
              !ledger.isEnding(request.sessionID)
        else {
            throw Refusal(outcome: .displayGone)
        }
        return area
    }

    private func findTargets(of request: WindowRequest) async throws(Refusal) -> [Target] {
        let areas = await displays()
        let area = try area(of: request, in: areas)
        let sightings = port.sightings()
        var targets: [Target] = []
        for (share, identity) in request.arrangement.windows.enumerated() {
            guard let index = sightings.firstIndex(where: {
                $0.windowID == identity.windowID && $0.processID == identity.ownerPID
            }) else {
                throw Refusal(outcome: .refused(.windowGone, windowID: identity.windowID))
            }
            let sighting = sightings[index]
            do throws(WindowFailure) {
                let window = try WindowMatch.find(sighting, above: Array(sightings[..<index]), port: port)
                guard isDone(window, request: request, area: area) || (window.canMove && !window.isFullScreen) else {
                    throw WindowFailure.refused
                }
                let home = WindowPlacement.display(of: window.frame, in: areas) ?? area
                targets.append(Target(sighting: sighting, window: window, home: home, share: share))
            } catch {
                throw Refusal(outcome: .refused(Self.refusal(for: error), windowID: identity.windowID))
            }
        }
        return targets
    }

    private func isDone(_ window: WindowState, request: WindowRequest, area: DisplayArea) -> Bool {
        guard case .one = request.arrangement else {
            return false
        }
        return window.isFullScreen && window.frame.isNear(area.frame)
    }

    private func place(
        _ target: Target,
        after previous: CGRect?,
        request: WindowRequest
    ) async throws(Refusal) -> Placed {
        var area = try await area(of: request, in: displays())
        guard !target.window.isFullScreen else {
            return Placed(frame: target.window.frame, area: area)
        }
        var frame = try write(target, in: area, after: previous, request: request)
        let areaNow = try await self.area(of: request, in: displays())
        if areaNow != area {
            area = areaNow
            frame = try write(target, in: area, after: previous, request: request)
        }
        guard WindowPlacement.fits(frame, in: area.visible) else {
            throw Refusal(outcome: .refused(.tooLarge, windowID: target.sighting.windowID))
        }
        return Placed(frame: frame, area: area)
    }

    private func write(
        _ target: Target,
        in area: DisplayArea,
        after previous: CGRect?,
        request: WindowRequest
    ) throws(Refusal) -> CGRect {
        let windowID = target.sighting.windowID
        guard request.mayWrite() else {
            throw Refusal(outcome: .blocked(.viewOnly))
        }
        let share = share(of: target, in: area, after: previous, arrangement: request.arrangement)
        let wanted = wantedFrame(for: target, in: share, arrangement: request.arrangement)
        guard remember(target, wanted: wanted, on: area, sessionID: request.sessionID) else {
            throw Refusal(outcome: .displayGone)
        }
        var frame: CGRect
        do throws(WindowFailure) {
            frame = try port.write(wanted, to: target.window, of: target.sighting.processID)
            if fillsItsPlace(target.window, request: request), isSmall(frame, in: share) {
                let center = WindowPlacement.centered(frame.size, in: share)
                frame = try port.write(center, to: target.window, of: target.sighting.processID)
            }
        } catch {
            throw Refusal(outcome: .refused(Self.refusal(for: error), windowID: windowID))
        }
        ledger.land(windowID, of: request.sessionID, at: frame, on: area)
        return frame
    }

    private func share(
        of target: Target,
        in area: DisplayArea,
        after previous: CGRect?,
        arrangement: WindowArrangement
    ) -> CGRect {
        let shares = WindowPlacement.frames(for: arrangement, in: area)
        guard let previous, !WindowPlacement.fits(previous, in: shares[0]) else {
            return shares[target.share]
        }
        return WindowPlacement.otherShare(of: previous, in: area.visible, split: WindowPlacement.split(of: area))
    }

    private func wantedFrame(for target: Target, in share: CGRect, arrangement: WindowArrangement) -> CGRect {
        let window = target.window
        if case .bringHere = arrangement {
            return WindowPlacement.broughtHere(window.frame, from: target.home.visible, to: share)
        }
        return window.canResize ? share : WindowPlacement.centered(window.frame.size, in: share)
    }

    private func fillsItsPlace(_ window: WindowState, request: WindowRequest) -> Bool {
        if case .bringHere = request.arrangement { false } else { window.canResize }
    }

    private func isSmall(_ frame: CGRect, in place: CGRect) -> Bool {
        place.width - frame.width > Self.gapToCenter || place.height - frame.height > Self.gapToCenter
    }

    private func settle(
        _ targets: [Target],
        frames: [CGRect],
        mayWrite: () -> Bool
    ) throws(Refusal) {
        for (target, frame) in zip(targets, frames) where !target.window.isFullScreen {
            let current = try? port.state(of: target.window.element).frame
            guard current?.isNear(frame) != true else {
                continue
            }
            guard mayWrite() else {
                throw Refusal(outcome: .blocked(.viewOnly))
            }
            let again = try? port.write(frame, to: target.window, of: target.sighting.processID)
            guard again?.isNear(frame) == true else {
                throw Refusal(outcome: .refused(.cannotMove, windowID: target.sighting.windowID))
            }
        }
    }

    private func raise(_ targets: [Target], mayWrite: () -> Bool) throws(Refusal) {
        for target in targets.reversed() {
            guard mayWrite() else {
                throw Refusal(outcome: .blocked(.viewOnly))
            }
            try? port.raise(target.window.element, of: target.sighting.processID)
        }
    }

    private func remember(_ target: Target, wanted: CGRect, on area: DisplayArea, sessionID: UUID) -> Bool {
        let original = target.window.frame
        return ledger.remember(target.sighting.windowID, of: sessionID, wanted: wanted, on: area, first: MovedWindow(
            element: target.window.element,
            processID: target.sighting.processID,
            original: original,
            home: target.home,
            placed: original,
            visited: area
        ))
    }

    private func putBack(_ before: [Before], request: WindowRequest) async {
        var displaced: [UInt32] = []
        for entry in before.reversed() {
            let isBack = await putBack(entry, request: request)
            if !isBack {
                displaced.append(entry.windowID)
            }
        }
        await keepReachable(displaced, of: request.sessionID, mayWrite: request.mayWrite)
    }

    private func putBack(_ entry: Before, request: WindowRequest) async -> Bool {
        var written: CGRect?
        for _ in 0 ..< Self.returnSteps {
            let place = await WindowPlacement.returned(entry.frame, from: entry.home, in: displays())
            guard place != written, let window = ledger[request.sessionID, entry.windowID], !window.isClaimed,
                  let state = try? port.state(of: window.element)
            else {
                break
            }
            var frame = state.frame
            if !frame.isNear(place), request.mayWrite() {
                frame = (try? port.write(place, to: state, of: window.processID)) ?? frame
            }
            ledger.change(entry.windowID, of: request.sessionID) { $0?.placed = frame }
            written = place
        }
        var isBack = false
        ledger.change(entry.windowID, of: request.sessionID) { window in
            if written != nil, let known = window, !known.isClaimed, known.placed.isNear(entry.frame) {
                let record = entry.record ?? known.keepingAnEarlierPlace(than: entry.frame, on: entry.home)
                window = record?.claimed(after: known.lostDisplayID)
                isBack = true
            }
        }
        return isBack
    }

    private static func refusal(for failure: WindowFailure) -> WindowRefusal {
        switch failure {
        case .notAllowed: .notAllowed
        case .noAnswer: .notResponding
        case .gone: .windowGone
        case .refused: .cannotMove
        }
    }
}

public extension WindowArranger {
    nonisolated func layout(of sessionID: UUID, on displayID: UInt32) -> WindowLayout {
        switch ledger.activeLayout(of: sessionID, on: displayID, in: port.sightings()) {
        case let .one(window): .one(window.windowID)
        case let .two(first, second): .two(first.windowID, second.windowID)
        case .bringHere, nil: .none
        }
    }

    nonisolated var sessionsWithMovedWindows: Set<UUID> {
        ledger.sessions
    }

    nonisolated func keepForNewShape(of sessionID: UUID, on displayID: UInt32) -> WindowArrangement? {
        ledger.keepForNewShape(of: sessionID, on: displayID, in: port.sightings())
    }

    nonisolated func hasWindowsThatFollow(_ sessionID: UUID) -> Bool {
        !ledger.followers(of: sessionID).isEmpty
    }

    nonisolated func claimWindows(of sessionID: UUID, after end: WindowReturnCause, areas: [DisplayArea]) {
        ledger.claim(sessionID, after: end, in: port.sightings(), areas: areas)
    }

    nonisolated func adoptMovesOfLockedMac(of sessionID: UUID, areas: [DisplayArea]) {
        ledger.adoptMoves(of: sessionID, in: port.sightings(), areas: areas)
    }

    nonisolated func claimedWindows(of sessionID: UUID) -> [UInt32] {
        ledger.claimed(of: sessionID)
    }
}

public extension WindowArranger {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }
}
