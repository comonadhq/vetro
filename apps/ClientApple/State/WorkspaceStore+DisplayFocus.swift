import CoreGraphics
import CoreProtocol
import Foundation

enum PendingSurfaceRequestKind: Equatable, Sendable {
    case selectDisplay(UInt32)
    case configureVirtualDisplay(VirtualDisplayRequest?)
    case focusWindow(WindowIdentity)
    case onlyThisDisplay(Bool)
    case surfaceSync
}

struct ClientDisplayFocusState: Equatable, Sendable {
    var activeOutcome: SurfaceOutcome?
    var lastNonZeroRevision: UInt64?
    var lastDisplayID: UInt32?
    var pendingRequestID: UUID?
    var pendingRequestKind: PendingSurfaceRequestKind?
    var availableWindows: [WindowDescriptor] = []
    var windowCatalogRevision: UInt64?
    var pendingWindowListRequestID: UUID?
    var isLoadingWindows = false
    var isDisplayFocusSheetPresented = false
    var surfaceNoticeBanner: LocalizedStringResource? { didSet { noticeCount += 1 } }
    private(set) var noticeCount = 0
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

    func selectDisplay(_ displayID: UInt32, keepsNotice: Bool = false) async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .selectDisplay(requestID: requestID, displayID: displayID),
            requestID: requestID,
            kind: .selectDisplay(displayID),
            releaseHeldInputs: true,
            keepsNotice: keepsNotice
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
            displayFocusState.surfaceNoticeBanner = "The Mac gave no answer."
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

    func requestSurfaceSync(keepsNotice: Bool = false) async {
        guard connectionState.isConnected else {
            return
        }
        let requestID = UUID()
        await sendSurfaceRequest(
            .requestSurfaceSync(requestID: requestID),
            requestID: requestID,
            kind: .surfaceSync,
            keepsNotice: keepsNotice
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
        forgetWindows()
        resetDeviceDisplayForSessionEnd()
        resetTextFocus()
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
        var wasOnlyThisDisplayRefused = false
        if let requestID = outcome.requestID, !answersPendingRequest(requestID) {
            guard displayFocusState.pendingRequestID == nil,
                  outcome.surfaceRevision > displayFocusState.lastNonZeroRevision ?? 0
            else {
                return
            }
        } else if outcome.requestID != nil {
            if case .configureVirtualDisplay(.some) = displayFocusState.pendingRequestKind {
                answersDisplayRequest = true
            }
            if firstScreen.wanted?.identity != nil {
                refusesWantedWindow = outcome.rejection != nil
                firstScreen.wanted = nil
            }
            wasOnlyThisDisplayRefused = displayFocusState.pendingRequestKind == .onlyThisDisplay(true)
                && outcome.rejection == .modeApplyRejected
            clearPendingSurfaceRequest()
        }
        let lastRevision = displayFocusState.lastNonZeroRevision ?? 0
        if outcome.surfaceRevision > 0, outcome.surfaceRevision < lastRevision {
            return
        }

        let previousOutcome = displayFocusState.activeOutcome
        let previousSurface = previousOutcome?.surface
        if previousOutcome?.surfaceRevision != outcome.surfaceRevision {
            discardLaterSteps()
            cancelWindowCheck()
            resetScrollTrackingForBlockedInput()
            forgetHeldInputs()
        }
        displayFocusState.activeOutcome = outcome
        if outcome.surfaceRevision > 0 {
            displayFocusState.lastNonZeroRevision = outcome.surfaceRevision
        }
        videoRenderer.applyAuthoritativeSurfaceRevision(outcome.surfaceRevision)
        applySurfaceDescriptor(outcome.surface)
        applySurfaceNotice(outcome: outcome, previousSurface: previousSurface)
        if wasOnlyThisDisplayRefused {
            displayFocusState.surfaceNoticeBanner = "Your Mac kept its own screens. Try again."
        }
        if answersDisplayRequest {
            vetroDisplayAnswered(rejection: outcome.rejection)
        }
        if refusesWantedWindow {
            wantedWindowDidNotOpen()
        }
        settleDeviceDisplay()
        performPendingAlertActionIfReady()
    }

    private func answersPendingRequest(_ requestID: UUID) -> Bool {
        !retiredSurfaceRequestIDs.contains(requestID) && displayFocusState.pendingRequestID == requestID
    }

    func handleUnreadableAnswer(_ error: ProtocolError, token: UUID) async {
        noteSupportDetail(error)
        cancelFailover()
        await tearDownDroppedSession(end: .unreadableAnswer, token: token, allowAutoFailover: false)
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
            displayFocusState.surfaceNoticeBanner = """
            Vetro does not know what the Mac shows. Choose a display in Windows.
            """
            await endArrangingWithNoDisplay()
            return
        }
        displayFocusState.surfaceNoticeBanner = "The Mac did not get the request. Try again."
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
            displayFocusState.surfaceNoticeBanner = """
            The Mac did not get the request. Check the network, then try again.
            """
            await endArrangingWithNoDisplay()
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
                    end: .networkFailed,
                    token: token,
                    allowAutoFailover: true
                )
                return
            }
            if kind == .surfaceSync {
                self.clearPendingSurfaceRequest()
                self.displayFocusState.surfaceNoticeBanner = """
                Vetro does not know what the Mac shows. Choose a display in Windows.
                """
                await self.endArrangingWithNoDisplay()
                return
            }
            self.displayFocusState.surfaceNoticeBanner = "The Mac did not change the picture in time. Try again."
            await self.requestSurfaceSync(keepsNotice: true)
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
            displayFocusState.lastDisplayID = info.displayID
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
        if let rejection = outcome.rejection, outcome.surface != .unavailable(.screenRecordingDenied) {
            displayFocusState.surfaceNoticeBanner = rejectionMessage(for: rejection)
            return
        }
        switch outcome.surface {
        case let .unavailable(reason):
            displayFocusState.surfaceNoticeBanner = unavailableMessage(for: reason)
        case .display:
            if previousSurface == .unavailable(.noDisplays) {
                displayFocusState.surfaceNoticeBanner = nil
            }
            if case .window = previousSurface, outcome.requestID == nil {
                displayFocusState.surfaceNoticeBanner = """
                The Mac does not show this window now, so you see the desktop. Choose a window in Windows.
                """
            }
        case .window:
            break
        }
    }

    func rejectionMessage(for rejection: SurfaceRejectionReason) -> LocalizedStringResource {
        switch rejection {
        case .viewOnlyBlocked:
            ControlRefusal.text
        case .virtualDisplayUnavailable:
            "This Mac cannot show Vetro Display now. Choose another display in Windows."
        case .modeApplyRejected:
            "The Mac does not support this size. Choose another text size."
        case .displayNotFound:
            "This display is not connected now. Choose another display in Windows."
        case .windowUnavailable, .staleWindowCatalog:
            "The Mac cannot show this window now. Choose another window in Windows."
        case .captureFailed:
            "The Mac could not show this. Choose another display or window."
        case .revisionExhausted:
            "This Session was open for too long. End it, then connect again."
        }
    }

    func unavailableMessage(for reason: SurfaceUnavailableReason) -> LocalizedStringResource {
        switch reason {
        case .noDisplays:
            block(of: .vetroDisplay) == nil
                ? "The Mac has no display now. Let Vetro make one for this device, or connect a display."
                : "The Mac has no display now. Open its lid or connect a display."
        case .screenRecordingDenied:
            "The Mac does not let Vetro see the screen. Open Vetro on the Mac and allow Screen Recording."
        case .windowClosed:
            "The Mac cannot show this window now. Choose another window in Windows."
        case .windowMinimized:
            "This window is in the Dock now. Open it on the Mac, or choose another window."
        case .captureFailed:
            "The Mac could not show this. Choose another display or window."
        case .revisionExhausted:
            "This Session was open for too long. End it, then connect again."
        case .virtualDisplayUnavailable:
            "This Mac cannot show Vetro Display now. Choose another display in Windows."
        }
    }
}
