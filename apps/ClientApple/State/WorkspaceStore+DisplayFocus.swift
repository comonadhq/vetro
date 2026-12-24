import CoreGraphics
import CoreProtocol
import Foundation

enum PendingSurfaceRequestKind: Equatable, Sendable {
    case selectDisplay(UInt32)
    case configureVirtualDisplay(VirtualDisplayRequest?)
    case focusWindow(WindowIdentity)
    case surfaceSync
}

struct ClientDisplayFocusState: Equatable, Sendable {
    var activeOutcome: SurfaceOutcome?
    var lastNonZeroRevision: UInt64?
    var pendingRequestID: UUID?
    var pendingRequestKind: PendingSurfaceRequestKind?
    var availableWindows: [WindowDescriptor] = []
    var windowCatalogRevision: UInt64?
    var pendingWindowListRequestID: UUID?
    var isLoadingWindows = false
    var isDisplayFocusSheetPresented = false
    var surfaceNoticeBanner: LocalizedStringResource?
}

extension WorkspaceStore {
    var canMutateVirtualDisplay: Bool {
        connectionState.isConnected && isEffectiveInputEnabled
    }

    var isVirtualDisplayActive: Bool {
        if case let .display(info) = displayFocusState.activeOutcome?.surface {
            return info.isVirtual
        }
        return false
    }

    var focusedWindowInfo: WindowSurfaceInfo? {
        if case let .window(info) = displayFocusState.activeOutcome?.surface {
            return info
        }
        return nil
    }

    var unavailableSurfaceReason: SurfaceUnavailableReason? {
        if case let .unavailable(reason) = displayFocusState.activeOutcome?.surface {
            return reason
        }
        return nil
    }

    var readyInputSurfaceRevision: UInt64? {
        guard connectionState.isConnected,
              displayFocusState.pendingRequestID == nil,
              let outcome = displayFocusState.activeOutcome,
              outcome.surfaceRevision > 0,
              videoRenderer.presentedSurfaceRevision == outcome.surfaceRevision
        else {
            return nil
        }
        return outcome.surfaceRevision
    }

    var cleanupInputSurfaceRevision: UInt64 {
        lastDispatchedSurfaceRevision ?? displayFocusState.lastNonZeroRevision ?? 1
    }

    func selectDisplay(_ displayID: UInt32) async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .selectDisplay(requestID: requestID, displayID: displayID),
            requestID: requestID,
            kind: .selectDisplay(displayID),
            releaseHeldInputs: true
        )
    }

    func refreshWindowCatalog() async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        displayFocusState.pendingWindowListRequestID = requestID
        displayFocusState.isLoadingWindows = true
        let sent = await sendControlMessageChecked(.listWindows(requestID: requestID))
        if !sent, displayFocusState.pendingWindowListRequestID == requestID {
            displayFocusState.pendingWindowListRequestID = nil
            displayFocusState.isLoadingWindows = false
            displayFocusState.surfaceNoticeBanner = "Could not load windows from Host."
        }
    }

    func focusWindow(_ identity: WindowIdentity) async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .focusWindow(requestID: requestID, identity: identity),
            requestID: requestID,
            kind: .focusWindow(identity),
            releaseHeldInputs: true
        )
    }

    func requestSurfaceSync() async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .requestSurfaceSync(requestID: requestID),
            requestID: requestID,
            kind: .surfaceSync
        )
    }

    func dismissSurfaceNotice() {
        displayFocusState.surfaceNoticeBanner = nil
    }

    func resetDisplayFocusStateForSessionEnd() {
        pendingSurfaceRequestTask?.cancel()
        pendingSurfaceRequestTask = nil
        pendingSurfaceWriteCompleted = false
        retiredSurfaceRequestIDs.removeAll()
        lastDispatchedSurfaceRevision = nil
        displayFocusState = ClientDisplayFocusState()
        resetDeviceDisplayForSessionEnd()
    }

    func applyDisplaysUpdated(_ displays: [DisplayDescriptor]) {
        guard case let .connected(hostName, _, hostInputEnabled) = connectionState else {
            return
        }
        connectionState = .connected(
            hostName: hostName,
            displays: displays,
            hostInputEnabled: hostInputEnabled
        )
    }

    func applyWindowList(requestID: UUID, catalogRevision: UInt64, windows: [WindowDescriptor]) -> Bool {
        if let pending = displayFocusState.pendingWindowListRequestID, pending != requestID {
            return false
        }
        if let existingRevision = displayFocusState.windowCatalogRevision, catalogRevision < existingRevision {
            return false
        }
        displayFocusState.pendingWindowListRequestID = nil
        displayFocusState.isLoadingWindows = false
        displayFocusState.windowCatalogRevision = catalogRevision
        displayFocusState.availableWindows = windows
        noteWindows(windows)
        return true
    }

    func applySurfaceChanged(_ outcome: SurfaceOutcome) {
        var answersDisplayRequest = false
        var refusesWantedWindow = false
        if let requestID = outcome.requestID {
            guard !retiredSurfaceRequestIDs.contains(requestID),
                  displayFocusState.pendingRequestID == requestID
            else {
                return
            }
            if case .configureVirtualDisplay(.some) = displayFocusState.pendingRequestKind {
                answersDisplayRequest = true
            }
            if firstScreen.wanted?.identity != nil {
                refusesWantedWindow = outcome.rejection != nil
                firstScreen.wanted = nil
            }
            clearPendingSurfaceRequest()
        }
        let lastRevision = displayFocusState.lastNonZeroRevision ?? 0
        if outcome.surfaceRevision > 0, outcome.surfaceRevision < lastRevision {
            return
        }

        let previousOutcome = displayFocusState.activeOutcome
        let previousSurface = previousOutcome?.surface
        if previousOutcome?.surfaceRevision != outcome.surfaceRevision {
            resetScrollTrackingForBlockedInput()
            _ = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
            dispatchedHeldScancodes.removeAll()
            _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
            _ = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        }
        displayFocusState.activeOutcome = outcome
        if outcome.surfaceRevision > 0 {
            displayFocusState.lastNonZeroRevision = outcome.surfaceRevision
        }
        videoRenderer.applyAuthoritativeSurfaceRevision(outcome.surfaceRevision)
        applySurfaceDescriptor(outcome.surface)
        applySurfaceNotice(outcome: outcome, previousSurface: previousSurface)
        if answersDisplayRequest {
            vetroDisplayAnswered(rejection: outcome.rejection)
        }
        if refusesWantedWindow {
            wantedWindowDidNotOpen()
        }
        settleDeviceDisplay()
    }

    func handleIncomingProtocolError(_ error: ProtocolError, token: UUID) async {
        cancelFailover()
        let reason = protocolErrorMessage(for: error)
        await tearDownDroppedSession(reason: reason, token: token, allowAutoFailover: false)
    }

    func protocolErrorMessage(for error: ProtocolError) -> LocalizedStringResource {
        if case let .unsupportedProtocolVersion(version) = error {
            return unsupportedProtocolVersionMessage(version)
        }
        return "Session closed due to protocol error: \(String(describing: error))"
    }

    func unsupportedProtocolVersionMessage(_ version: UInt16) -> LocalizedStringResource {
        """
        Incompatible Vetro protocol version \(version). \
        Update both Mac and iPhone/iPad apps to protocol v\(ControlMessage.currentProtocolVersion).
        """
    }

    func sendSurfaceRequest(
        _ message: ControlMessage,
        requestID: UUID,
        kind: PendingSurfaceRequestKind,
        releaseHeldInputs: Bool = false,
        keepsNotice: Bool = false
    ) async {
        let token = activeSessionToken
        surfaceRequestStarts(kind)
        if let previousID = displayFocusState.pendingRequestID {
            retiredSurfaceRequestIDs.insert(previousID)
        }
        pendingSurfaceRequestTask?.cancel()
        displayFocusState.pendingRequestID = requestID
        displayFocusState.pendingRequestKind = kind
        if kind != .surfaceSync {
            deviceDisplay.isFirstRequestDue = false
        }
        if !keepsNotice {
            displayFocusState.surfaceNoticeBanner = nil
        }
        pendingSurfaceWriteCompleted = false
        schedulePendingSurfaceTimeout(requestID: requestID, kind: kind, token: token)

        if releaseHeldInputs {
            await releaseHeldInputsWithoutPause()
            guard activeSessionToken == token, displayFocusState.pendingRequestID == requestID else {
                return
            }
        }
        let sent = await sendControlMessageChecked(message)
        guard activeSessionToken == token, displayFocusState.pendingRequestID == requestID else {
            return
        }
        pendingSurfaceWriteCompleted = true
        if !sent {
            await handleSurfaceWriteFailure(for: requestID, kind: kind, token: token)
        }
    }

    private func handleSurfaceWriteFailure(
        for _: UUID,
        kind: PendingSurfaceRequestKind,
        token: UUID
    ) async {
        clearPendingSurfaceRequest()
        if kind == .surfaceSync {
            displayFocusState.surfaceNoticeBanner = "Could not sync display state with Host."
            return
        }
        displayFocusState.surfaceNoticeBanner = "Display request write failed. Syncing Host state."
        guard activeSessionToken == token, connectionState.isConnected else {
            return
        }
        let syncID = UUID()
        displayFocusState.pendingRequestID = syncID
        displayFocusState.pendingRequestKind = .surfaceSync
        pendingSurfaceWriteCompleted = false
        schedulePendingSurfaceTimeout(requestID: syncID, kind: .surfaceSync, token: token)
        let syncSent = await sendControlMessageChecked(.requestSurfaceSync(requestID: syncID))
        guard activeSessionToken == token, displayFocusState.pendingRequestID == syncID else {
            return
        }
        pendingSurfaceWriteCompleted = true
        if !syncSent {
            clearPendingSurfaceRequest()
            displayFocusState.surfaceNoticeBanner = "Display request failed. Check connection to Host."
        }
    }

    private func schedulePendingSurfaceTimeout(
        requestID: UUID,
        kind: PendingSurfaceRequestKind,
        token: UUID
    ) {
        let timeout = surfaceRequestTimeout
        pendingSurfaceRequestTask?.cancel()
        pendingSurfaceRequestTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled,
                  let self,
                  self.activeSessionToken == token,
                  self.displayFocusState.pendingRequestID == requestID
            else {
                return
            }
            if !self.pendingSurfaceWriteCompleted {
                await self.tearDownDroppedSession(
                    reason: "Display request write stalled.",
                    token: token,
                    allowAutoFailover: true
                )
                return
            }
            if kind == .surfaceSync {
                self.clearPendingSurfaceRequest()
                self.displayFocusState.surfaceNoticeBanner = "Display state sync timed out."
                return
            }
            self.displayFocusState.surfaceNoticeBanner = "Display switch timed out. Syncing Host state."
            await self.requestSurfaceSync()
        }
    }

    private func clearPendingSurfaceRequest() {
        if let pendingID = displayFocusState.pendingRequestID {
            retiredSurfaceRequestIDs.insert(pendingID)
        }
        pendingSurfaceRequestTask?.cancel()
        pendingSurfaceRequestTask = nil
        pendingSurfaceWriteCompleted = false
        displayFocusState.pendingRequestID = nil
        displayFocusState.pendingRequestKind = nil
    }

    private func applySurfaceDescriptor(_ surface: SurfaceDescriptor) {
        switch surface {
        case let .display(info):
            activeDisplayID = info.displayID
            if info.isVirtual {
                vetroDisplayAppeared(info.displayID)
            }
        case .window:
            activeDisplayID = nil
        case .unavailable:
            activeDisplayID = nil
        }
    }

    private func applySurfaceNotice(outcome: SurfaceOutcome, previousSurface: SurfaceDescriptor?) {
        guard !keepsStopReason(for: outcome) else { return showInputBlockNotice() }
        if let rejection = outcome.rejection {
            displayFocusState.surfaceNoticeBanner = rejectionMessage(for: rejection)
            return
        }
        switch outcome.surface {
        case let .unavailable(reason):
            displayFocusState.surfaceNoticeBanner = unavailableMessage(for: reason)
        case .display:
            if case .window = previousSurface, outcome.requestID == nil {
                displayFocusState.surfaceNoticeBanner = "Focused window ended. Switched back to display."
            }
        case .window:
            break
        }
    }

    private func rejectionMessage(for rejection: SurfaceRejectionReason) -> LocalizedStringResource {
        switch rejection {
        case .viewOnlyBlocked:
            "View-Only mode does not allow Vetro Display changes."
        case .virtualDisplayUnavailable:
            "Vetro Display is unavailable on this Mac. Using physical display."
        case .modeApplyRejected:
            "Could not apply the requested Vetro Display mode. Kept previous mode."
        case .displayNotFound:
            "Selected display is no longer connected."
        case .windowUnavailable:
            "Selected window is no longer available."
        case .staleWindowCatalog:
            "Window list changed. Refresh and select a window again."
        case .captureFailed:
            "Mac could not switch capture to the requested surface."
        case .revisionExhausted:
            "Reconnect to continue after surface revision limit."
        }
    }

    private func unavailableMessage(for reason: SurfaceUnavailableReason) -> LocalizedStringResource {
        switch reason {
        case .noDisplays:
            "No display is available on your Mac."
        case .screenRecordingDenied:
            "Screen Recording permission is required on your Mac."
        case .windowClosed:
            "The focused window closed."
        case .windowMinimized:
            "The focused window was minimized."
        case .captureFailed:
            "Display capture failed on your Mac."
        case .revisionExhausted:
            "Reconnect to continue after surface revision limit."
        case .virtualDisplayUnavailable:
            "Vetro Display is unavailable on your Mac."
        }
    }
}
