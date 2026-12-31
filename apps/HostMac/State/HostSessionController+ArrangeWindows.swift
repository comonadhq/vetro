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
        guard activeSessionID == sessionID else { return }
        if surfaceState.windowCatalogRevision.current == nextRevision {
            let pairs = entries.map { ($0.descriptor.identity, $0) }
            surfaceState.advertisedWindows = Dictionary(uniqueKeysWithValues: pairs)
        }
        await sendNames(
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
            windows.lists.run { [weak self] in
                await self?.windows.enqueue {
                    await self?.sendWindowBoard(to: requestID, sessionID: sessionID, on: host)
                }.value
            }
        case let .arrange(requestID, displayID, arrangement):
            windows.arrangements.run { [weak self] in
                await self?.windows.enqueue {
                    guard let self, self.activeSessionID == sessionID else {
                        return
                    }
                    let outcome = await self.arrange(arrangement, on: displayID, sessionID: sessionID)
                    await self.sendControl(
                        .windows(.arranged(requestID: requestID, outcome)),
                        sessionID: sessionID,
                        on: host
                    )
                }.value
            }
        case let .icons(requestID, request):
            answers.icons.run { [weak self] in
                await self?.sendWindowIcons(request, to: requestID, sessionID: sessionID, on: host)
            }
        case .listed, .arranged, .icon:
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
        await returnWindows(of: sessionID, after: .displayOff(displayID), until: .now + Self.windowReturnTime)
        return nil
    }

    func arrangeAgain(_ arrangement: WindowArrangement?, sessionID: UUID) {
        guard arrangement != nil || windows.arranger.hasWindowsThatFollow(sessionID) else {
            return
        }
        let mac = power.powerControlPort
        windows.enqueue { [weak self] in
            guard let self, case let .display(info) = self.surfaceState.activeOutcome?.surface else {
                return
            }
            if let area = await self.settledArea(of: info), let arrangement,
               self.shownDisplayID == area.displayID, self.windowMoveBlock == nil,
               let request = self.windowRequest(arrangement, on: area.displayID, sessionID: sessionID) {
                _ = await self.windows.arranger.arrange(request)
            }
            await self.windows.arranger.followDisplay(sessionID) { !mac.isScreenLocked() }
        }
    }

    func returnWindows(of sessionID: UUID?, until deadline: ContinuousClock.Instant) async {
        guard let sessionID else {
            return
        }
        let limit = min(deadline, .now + Self.windowReturnTime)
        let lookup = Task { [virtualDisplayManager] in
            await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
        }
        let displayID = await TeardownDeadline.wait(for: lookup, until: limit).flatMap(\.self)
        await returnWindows(of: sessionID, after: .sessionEnd(vetroDisplayID: displayID), until: limit)
    }

    private func returnWindows(
        of sessionID: UUID,
        after end: WindowReturnCause,
        until limit: ContinuousClock.Instant
    ) async {
        windows.arranger.claimWindows(of: sessionID, after: end, areas: windows.displays.areas())
        await TeardownDeadline.wait(for: giveWindowsBack(of: sessionID), until: limit)
    }

    func returnWindowsAfterUnlock() {
        for sessionID in windows.arranger.sessionsWithMovedWindows {
            if windows.epochsOfLockedReturns.removeValue(forKey: sessionID) == hostingEpoch {
                windows.arranger.adoptMovesOfLockedMac(of: sessionID, areas: windows.displays.areas())
            }
            giveWindowsBack(of: sessionID)
        }
    }

    @discardableResult
    private func giveWindowsBack(of sessionID: UUID) -> Task<Void, Never> {
        let arranger = windows.arranger
        let windowIDs = arranger.claimedWindows(of: sessionID)
        return Task { @MainActor [weak self] in
            for attempt in 0 ..< Self.windowReturnAttempts {
                if attempt > 0 {
                    try? await Task.sleep(for: Self.windowReturnPause)
                }
                guard self?.startsReturn(of: sessionID) == true else {
                    return
                }
                await arranger.returnClaimedWindows(of: sessionID)
            }
            if self?.startsReturn(of: sessionID) == true {
                await arranger.endReturn(windowIDs, of: sessionID)
            }
        }
    }

    private func startsReturn(of sessionID: UUID) -> Bool {
        guard !windows.arranger.claimedWindows(of: sessionID).isEmpty else {
            return false
        }
        guard !power.powerControlPort.isScreenLocked() else {
            windows.epochsOfLockedReturns[sessionID] = hostingEpoch
            return false
        }
        return true
    }

    func makeWindowListSendAuthorization() -> ControlSendAuthorization {
        let isOpen = makeNamesMayLeave()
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
        if isRemoteInputPausedForLocalConfirmation {
            return .viewOnly
        }
        return currentInputBlock.flatMap { $0 == .passwordField ? nil : $0 }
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
        await sendNames(
            .windows(.listed(requestID: requestID, answer)),
            whenBlocked: .windows(.listed(requestID: requestID, .blocked(windowListBlock ?? .screenLocked))),
            sessionID: sessionID,
            on: host
        )
    }

    func sendNames(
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
        let listed = Set(board?.windows.map(\.window.identity) ?? [])
        let advertised = entries.filter { listed.contains($0.descriptor.identity) }
        let pairs = advertised.map { ($0.descriptor.identity, $0) }
        surfaceState.advertisedWindows = Dictionary(uniqueKeysWithValues: pairs)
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
        guard shownDisplayID == displayID else {
            return .displayGone
        }
        if let unknown = arrangement.windows.first(where: { surfaceState.advertisedWindows[$0] == nil }) {
            return .refused(.windowGone, windowID: unknown.windowID)
        }
        guard let request = windowRequest(arrangement, on: displayID, sessionID: sessionID) else {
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
        on displayID: UInt32,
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
            displayID: displayID,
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
