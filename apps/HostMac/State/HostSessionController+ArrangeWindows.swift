import AccessibilityReader
import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import VirtualDisplayRuntime

extension HostSessionController {
    func handleListWindows(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let nextRevision: UInt64
        do {
            nextRevision = try surfaceState.windowCatalogRevision.next()
        } catch {
            let exhausted = SurfaceOutcome.unavailable(
                .revisionExhausted,
                requestID: requestID,
                rejection: .revisionExhausted
            )
            await publishSurfaceOutcome(exhausted, sessionID: sessionID, on: host)
            return
        }
        var entries: [AdvertisedWindowEntry] = []
        if windowListBlock == nil {
            entries = await (try? captureCoordinator.listWindows(catalogRevision: nextRevision)) ?? []
        }
        guard activeSessionID == sessionID else {
            return
        }
        surfaceState.advertisedWindows = Dictionary(uniqueKeysWithValues: entries.map { ($0.descriptor.identity, $0) })
        await sendWindowNames(
            .windowList(requestID: requestID, catalogRevision: nextRevision, windows: entries.map(\.descriptor)),
            whenBlocked: .windowList(requestID: requestID, catalogRevision: nextRevision, windows: []),
            sessionID: sessionID,
            on: host
        )
    }

    func handleWindowsControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) -> Bool {
        guard case let .windows(message) = message else {
            return false
        }
        switch message {
        case let .list(requestID):
            windows.enqueue { [weak self] in
                await self?.sendWindowBoard(to: requestID, sessionID: sessionID, on: host)
            }
        case let .arrange(requestID, displayID, arrangement):
            windows.enqueue { [weak self] in
                guard let self, self.activeSessionID == sessionID else {
                    return
                }
                let outcome = await self.arrange(arrangement, on: displayID, sessionID: sessionID)
                await self.sendControl(
                    .windows(.arranged(requestID: requestID, outcome)),
                    sessionID: sessionID,
                    on: host
                )
            }
        case .listed, .arranged:
            break
        }
        return true
    }

    func prepareWindows(
        for request: VirtualDisplayRequest?,
        sessionID: UUID
    ) async -> WindowArrangement? {
        guard let displayID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID) else {
            return nil
        }
        guard request == nil else {
            return windows.arranger.keepForNewShape(of: sessionID, on: displayID)
        }
        await returnWindows(of: sessionID, on: displayID, until: .now + Self.windowReturnTime)
        return nil
    }

    func arrangeAgain(_ arrangement: WindowArrangement?, sessionID: UUID) {
        guard arrangement != nil || windows.arranger.hasWindowsThatFollow(sessionID) else {
            return
        }
        windows.enqueue { [weak self] in
            guard let self, case let .display(info) = self.surfaceState.activeOutcome?.surface else {
                return
            }
            if let area = await self.settledArea(of: info), let arrangement,
               self.shownDisplayID == area.displayID, self.windowMoveBlock == nil,
               let request = self.windowRequest(arrangement, in: area, sessionID: sessionID) {
                _ = await self.windows.arranger.arrange(request)
            }
            await self.windows.arranger.followDisplay(sessionID)
        }
    }

    func returnWindows(
        of sessionID: UUID?,
        on displayID: UInt32? = nil,
        until deadline: ContinuousClock.Instant
    ) async {
        guard let sessionID else {
            return
        }
        windows.arranger.claimWindows(of: sessionID, on: displayID)
        let work = giveWindowsBack(of: sessionID)
        await TeardownDeadline.wait(for: work, until: min(deadline, .now + Self.windowReturnTime))
    }

    func returnWindowsAfterUnlock() {
        for sessionID in windows.arranger.sessionsWithMovedWindows {
            giveWindowsBack(of: sessionID)
        }
    }

    @discardableResult
    private func giveWindowsBack(of sessionID: UUID) -> Task<Void, Never> {
        let arranger = windows.arranger
        let displays = windows.displays
        let mac = power.powerControlPort
        return Task { @MainActor in
            for attempt in 0 ..< Self.windowReturnAttempts {
                if attempt > 0 {
                    try? await Task.sleep(for: Self.windowReturnPause)
                }
                guard arranger.hasClaimedWindows(of: sessionID), !mac.isScreenLocked() else {
                    return
                }
                await arranger.returnClaimedWindows(of: sessionID, areas: displays.areas())
            }
        }
    }

    func makeWindowListSendAuthorization() -> ControlSendAuthorization {
        let mac = power.powerControlPort
        let sharing = surfaceState.sharingMirror
        let isOpen: @Sendable () -> Bool = { sharing.isAllowed() && !mac.isScreenLockedForInput() }
        return ControlSendAuthorization(
            isAuthorized: isOpen,
            performAuthorizedSubmit: { submit in
                guard isOpen() else {
                    return false
                }
                submit()
                return true
            }
        )
    }

    private static let windowReturnTime = Duration.milliseconds(300)
    private static let windowReturnPause = Duration.seconds(1)
    private static let windowReturnAttempts = 5

    var windowListBlock: InputBlockReason? {
        if power.powerControlPort.isScreenLockedForInput() {
            return .screenLocked
        }
        if surfaceState.isCaptureSuppressedByUserStop {
            return .sharingStopped
        }
        return isScreenRecordingUnavailable ? .screenRecordingMissing : nil
    }

    private var windowMoveBlock: InputBlockReason? {
        currentInputBlock.flatMap { $0 == .passwordField ? nil : $0 }
    }

    private var shownDisplayID: UInt32? {
        guard case let .display(info) = surfaceState.activeOutcome?.surface else {
            return nil
        }
        return info.displayID
    }

    private func sendWindowBoard(to requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let answer = await windowBoard(sessionID: sessionID), activeSessionID == sessionID else {
            return
        }
        await sendWindowNames(
            .windows(.listed(requestID: requestID, answer)),
            whenBlocked: .windows(.listed(requestID: requestID, .blocked(windowListBlock ?? .screenLocked))),
            sessionID: sessionID,
            on: host
        )
    }

    func sendWindowNames(
        _ names: ControlMessage,
        whenBlocked refusal: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let primary = try? WireFrame(channel: .control, payload: names.encode()),
              let fallback = try? WireFrame(channel: .control, payload: refusal.encode())
        else {
            return
        }
        _ = try? await host.sendSelectedFrame(
            primary: primary,
            fallback: fallback,
            forSession: sessionID,
            authorization: makeWindowListSendAuthorization()
        )
    }

    private func windowBoard(sessionID: UUID) async -> WindowBoardAnswer? {
        if let block = windowListBlock {
            return .blocked(block)
        }
        guard activeSessionID == sessionID, let revision = try? surfaceState.windowCatalogRevision.next() else {
            return nil
        }
        let entries = await (try? captureCoordinator.listWindows(catalogRevision: revision)) ?? []
        let sightings = await windows.arranger.listedWindows()
        var layout = WindowLayout.none
        if let shownDisplayID {
            layout = windows.arranger.layout(of: sessionID, on: shownDisplayID)
        }
        guard activeSessionID == sessionID, surfaceState.windowCatalogRevision.current == revision else {
            return nil
        }
        surfaceState.advertisedWindows = Dictionary(uniqueKeysWithValues: entries.map { ($0.descriptor.identity, $0) })
        let areas = windows.displays.areas()
        let rows = sightings.compactMap { sighting -> BoardWindow? in
            guard let entry = entries.first(where: {
                $0.descriptor.identity.windowID == sighting.windowID
                    && $0.descriptor.identity.ownerPID == sighting.processID
            }) else {
                return nil
            }
            let display = WindowPlacement.display(of: sighting.frame, in: areas)
            return BoardWindow(window: entry.descriptor, displayID: display?.displayID ?? 0)
        }
        let board = try? WindowBoard(
            revision: revision,
            layout: layout,
            windows: Array(rows.prefix(WindowBoardLimits.maxWindows))
        )
        return board.map(WindowBoardAnswer.board)
    }

    private func arrange(
        _ arrangement: WindowArrangement,
        on displayID: UInt32,
        sessionID: UUID
    ) async -> WindowArrangeOutcome {
        if let block = windowMoveBlock {
            return .blocked(block)
        }
        guard shownDisplayID == displayID,
              let area = windows.displays.areas().first(where: { $0.displayID == displayID })
        else {
            return .displayGone
        }
        if let unknown = arrangement.windows.first(where: { surfaceState.advertisedWindows[$0] == nil }) {
            return .refused(.windowGone, windowID: unknown.windowID)
        }
        guard let request = windowRequest(arrangement, in: area, sessionID: sessionID) else {
            return .blocked(.viewOnly)
        }
        let outcome = await windows.arranger.arrange(request)
        switch outcome {
        case .done:
            if let first = arrangement.windows.first, request.mayWrite() {
                windows.activate(first.ownerPID)
            }
            return outcome
        case .blocked:
            return .blocked(
                accessibilityChecker.isAccessibilityTrusted()
                    ? windowMoveBlock ?? .viewOnly
                    : .accessibilityMissing
            )
        case .refused, .displayGone:
            return outcome
        }
    }

    private func windowRequest(
        _ arrangement: WindowArrangement,
        in area: DisplayArea,
        sessionID: UUID
    ) -> WindowRequest? {
        let gate = care.authorityGate
        guard let grant = gate.captureConfirmGrant(for: sessionID) else {
            return nil
        }
        let checker = accessibilityChecker
        let mac = power.powerControlPort
        let sharing = surfaceState.sharingMirror
        return WindowRequest(
            sessionID: sessionID,
            arrangement: arrangement,
            area: area,
            areas: windows.displays.areas(),
            mayWrite: {
                gate.isValid(grant) && checker.isAccessibilityTrusted()
                    && sharing.isAllowed() && !mac.isScreenLockedForInput()
            }
        )
    }

    private func settledArea(of info: DisplaySurfaceInfo) async -> DisplayArea? {
        var area: DisplayArea?
        for _ in 0 ..< 10 {
            area = windows.displays.areas().first { $0.displayID == info.displayID }
            if let area, area.frame.width * CGFloat(info.scaleFactor) == CGFloat(info.width),
               area.frame.height * CGFloat(info.scaleFactor) == CGFloat(info.height) {
                return area
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return area
    }
}
