import CoreGraphics
import CoreProtocol
import Dispatch
import Foundation

public struct WindowRequest: Sendable {
    public let sessionID: UUID
    public let arrangement: WindowArrangement
    public let area: DisplayArea
    public let areas: [DisplayArea]
    public let mayWrite: @Sendable () -> Bool

    public init(
        sessionID: UUID,
        arrangement: WindowArrangement,
        area: DisplayArea,
        areas: [DisplayArea],
        mayWrite: @escaping @Sendable () -> Bool
    ) {
        self.sessionID = sessionID
        self.arrangement = arrangement
        self.area = area
        self.areas = areas
        self.mayWrite = mayWrite
    }
}

public actor WindowArranger {
    private struct Target {
        let sighting: WindowSighting
        let window: WindowState
        let place: CGRect
    }

    private struct Before {
        let windowID: UInt32
        let frame: CGRect
        let record: MovedWindow?
    }

    private struct Refusal: Error {
        let outcome: WindowArrangeOutcome
    }

    static let sheetSearchTime = Duration.seconds(1)
    static let settleTime = Duration.milliseconds(600)
    static let gapToCenter: CGFloat = 40

    private let port: any WindowPort
    private let ledger = WindowLedger()
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.windows", qos: .userInitiated)

    public init(port: any WindowPort) {
        self.port = port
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

    public func followDisplay(_ sessionID: UUID) async {
        await port.pause(for: Self.settleTime)
        ledger.follow(sessionID, in: port.sightings())
    }

    public func returnClaimedWindows(of sessionID: UUID, areas: [DisplayArea]) {
        for (windowID, window) in ledger.claimed(of: sessionID) where giveBack(window, areas: areas) {
            ledger[sessionID, windowID] = nil
        }
    }

    public func arrange(_ request: WindowRequest) async -> WindowArrangeOutcome {
        let start = ledger.begin(request.arrangement, of: request.sessionID, on: request.area.displayID)
        var layout: PlacedLayout?
        defer { ledger.end(of: request.sessionID, layout: layout) }
        var before: [Before] = []
        do {
            let targets = try findTargets(of: request)
            var frames: [CGRect] = []
            for target in targets {
                before.append(Before(
                    windowID: target.sighting.windowID,
                    frame: target.window.frame,
                    record: ledger[request.sessionID, target.sighting.windowID]
                ))
                try frames.append(place(target, after: frames.last, request: request))
            }
            await port.pause(for: Self.settleTime)
            guard !wereReturned(targets, sessionID: request.sessionID) else {
                return .displayGone
            }
            if ledger.shapeCount == start {
                try settle(targets, frames: frames, mayWrite: request.mayWrite)
            }
            try raise(targets, mayWrite: request.mayWrite)
            layout = PlacedLayout(arrangement: request.arrangement, area: request.area, frames: frames)
            return .done
        } catch {
            putBack(before, request: request)
            return error.outcome
        }
    }

    private func wereReturned(_ targets: [Target], sessionID: UUID) -> Bool {
        targets.contains { target in
            !target.window.isFullScreen && ledger[sessionID, target.sighting.windowID]?.isClaimed != false
        }
    }

    private func findTargets(of request: WindowRequest) throws(Refusal) -> [Target] {
        let sightings = port.sightings()
        let places = WindowPlacement.frames(for: request.arrangement, in: request.area)
        var targets: [Target] = []
        for (identity, place) in zip(request.arrangement.windows, places) {
            guard let index = sightings.firstIndex(where: {
                $0.windowID == identity.windowID && $0.processID == identity.ownerPID
            }) else {
                throw Refusal(outcome: .refused(.windowGone, windowID: identity.windowID))
            }
            let sighting = sightings[index]
            do throws(WindowFailure) {
                let window = try WindowMatch.find(sighting, above: Array(sightings[..<index]), port: port)
                guard isDone(window, request: request) || (window.canMove && !window.isFullScreen) else {
                    throw WindowFailure.refused
                }
                targets.append(Target(sighting: sighting, window: window, place: place))
            } catch {
                throw Refusal(outcome: .refused(Self.refusal(for: error), windowID: identity.windowID))
            }
        }
        return targets
    }

    private func isDone(_ window: WindowState, request: WindowRequest) -> Bool {
        guard case .one = request.arrangement else {
            return false
        }
        return window.isFullScreen && window.frame.isNear(request.area.frame)
    }

    private func wantedFrame(for window: WindowState, in place: CGRect, request: WindowRequest) -> CGRect {
        if case .bringHere = request.arrangement {
            let source = WindowPlacement.display(of: window.frame, in: request.areas)?.visible ?? request.area.visible
            return WindowPlacement.broughtHere(window.frame, from: source, to: place)
        }
        return window.canResize ? place : WindowPlacement.centered(window.frame.size, in: place)
    }

    private func place(
        _ target: Target,
        after previous: CGRect?,
        request: WindowRequest
    ) throws(Refusal) -> CGRect {
        let windowID = target.sighting.windowID
        guard request.mayWrite() else {
            throw Refusal(outcome: .blocked(.viewOnly))
        }
        guard !target.window.isFullScreen else {
            return target.window.frame
        }
        var place = target.place
        if let previous, !WindowPlacement.fits(previous, in: firstShare(of: request)) {
            let split = WindowPlacement.split(of: request.area)
            place = WindowPlacement.otherShare(of: previous, in: request.area.visible, split: split)
        }
        let wanted = wantedFrame(for: target.window, in: place, request: request)
        remember(target, wanted: wanted, request: request)
        var frame: CGRect
        do throws(WindowFailure) {
            frame = try port.write(wanted, to: target.window, of: target.sighting.processID)
            if fillsItsPlace(target.window, request: request), isSmall(frame, in: place) {
                let center = WindowPlacement.centered(frame.size, in: place)
                frame = try port.write(center, to: target.window, of: target.sighting.processID)
            }
        } catch {
            throw Refusal(outcome: .refused(Self.refusal(for: error), windowID: windowID))
        }
        ledger[request.sessionID, windowID]?.placed = frame
        ledger[request.sessionID, windowID]?.wanted = nil
        guard WindowPlacement.fits(frame, in: request.area.visible) else {
            throw Refusal(outcome: .refused(.tooLarge, windowID: windowID))
        }
        return frame
    }

    private func fillsItsPlace(_ window: WindowState, request: WindowRequest) -> Bool {
        if case .bringHere = request.arrangement { false } else { window.canResize }
    }

    private func isSmall(_ frame: CGRect, in place: CGRect) -> Bool {
        place.width - frame.width > Self.gapToCenter || place.height - frame.height > Self.gapToCenter
    }

    private func firstShare(of request: WindowRequest) -> CGRect {
        WindowPlacement.frames(for: request.arrangement, in: request.area)[0]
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

    private func remember(_ target: Target, wanted: CGRect, request: WindowRequest) {
        let original = target.window.frame
        var record = ledger[request.sessionID, target.sighting.windowID] ?? MovedWindow(
            element: target.window.element,
            processID: target.sighting.processID,
            original: original,
            home: WindowPlacement.display(of: original, in: request.areas) ?? request.area,
            placed: original,
            visitedDisplayID: request.area.displayID
        )
        record.wanted = wanted
        record.visitedDisplayID = request.area.displayID
        record.followsDisplay = false
        record.isClaimed = false
        ledger[request.sessionID, target.sighting.windowID] = record
    }

    private func putBack(_ before: [Before], request: WindowRequest) {
        for entry in before.reversed() {
            guard let window = ledger[request.sessionID, entry.windowID],
                  let state = try? port.state(of: window.element)
            else {
                continue
            }
            var frame = state.frame
            if !frame.isNear(entry.frame), request.mayWrite() {
                frame = (try? port.write(entry.frame, to: state, of: window.processID)) ?? frame
            }
            if frame.isNear(entry.frame) {
                ledger[request.sessionID, entry.windowID] = entry.record
            } else {
                ledger[request.sessionID, entry.windowID]?.placed = frame
            }
        }
    }

    private func giveBack(_ window: MovedWindow, areas: [DisplayArea]) -> Bool {
        guard let home = areas.first(where: { $0.uuid == window.home.uuid }) else {
            return true
        }
        let frame = window.original.offsetBy(
            dx: home.frame.minX - window.home.frame.minX,
            dy: home.frame.minY - window.home.frame.minY
        )
        do throws(WindowFailure) {
            let state = try port.state(of: window.element)
            if !state.isFullScreen {
                _ = try port.write(frame, to: state, of: window.processID)
            }
            return true
        } catch {
            return error != .noAnswer
        }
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
        ledger.hasFollowers(of: sessionID)
    }

    nonisolated func claimWindows(of sessionID: UUID, on displayID: UInt32? = nil) {
        ledger.claim(sessionID, on: displayID, in: port.sightings())
    }

    nonisolated func hasClaimedWindows(of sessionID: UUID) -> Bool {
        !ledger.claimed(of: sessionID).isEmpty
    }
}

public extension WindowArranger {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }
}
