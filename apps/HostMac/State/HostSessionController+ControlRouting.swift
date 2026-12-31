import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func recover(from error: InputEngineError, sessionID: UUID, on host: HostSessionArbiter) async {
        switch error {
        case .accessibilityPermissionMissing:
            await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
        case .surfaceGeometryChanged:
            await handleFocusedWindowGeometryInvalidated(sessionID: sessionID, on: host)
        case .protocolViolation(.inputDisabledByHost), .sessionInactive, .surfaceUnavailable, .staleSurfaceToken,
             .pointerOutsideSurface, .surfaceOccluded, .focusedApplicationNotFrontmost, .screenLocked,
             .secureEventInputActive:
            return
        case .protocolViolation, .eventCreationFailed, .surfaceRevisionExhausted:
            lastError = HostErrorNotice(
                area: .session,
                message: "This Mac could not follow the phone. Connect again from the phone.",
                cause: error
            )
        }
    }

    func handleDelegatedControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        if receiveCompanionCommand(message, sessionID: sessionID, on: host)
            || handleMicrophoneControlMessage(message, sessionID: sessionID, on: host)
            || handleWindowsControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleSurfaceControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleSystemAndSecurityControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleAnswerAndInputControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        return await handleHostUpdateControlMessage(message, sessionID: sessionID, on: host)
    }

    private func handleSystemAndSecurityControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        if await handlePowerAndResourceControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleCareControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleBiometricUnlockControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handlePasswordFillControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleBiometricReconfirmControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleMenuControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if case let .clipboard(message) = message {
            await handleClipboardMessage(message)
            return true
        }
        return false
    }

    private func handleAnswerAndInputControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        if await handleMacStateMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleTouchControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleApprovalControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleJobControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        return await handleAskControlMessage(message, sessionID: sessionID, on: host)
    }

    private func handleMacStateMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case .device(.requestMacHardwareIcon):
            guard activeSessionID == sessionID, activeSessionWelcomeSent,
                  answers.macIconSession != sessionID else { return true }
            answers.macIconSession = sessionID
            if let icon = await MacIconRenderer.computer(), activeSessionID == sessionID, activeSessionWelcomeSent {
                await sendControl(.device(.macHardwareIcon(icon)), sessionID: sessionID, on: host)
            }
        case let .blackScreens(message):
            handleBlackScreensMessage(message, sessionID: sessionID, on: host)
        case let .leaveField(message):
            handleLeaveFieldMessage(message, sessionID: sessionID, on: host)
        default:
            return false
        }
        return true
    }

    private func handleSurfaceControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .selectDisplay(requestID, displayID):
            await handleSelectDisplay(requestID: requestID, displayID: displayID, sessionID: sessionID, on: host)
            return true
        case let .configureVirtualDisplay(requestID, request):
            await handleConfigureVirtualDisplay(
                requestID: requestID,
                request: request,
                sessionID: sessionID,
                on: host
            )
            return true
        case let .listWindows(requestID):
            await handleListWindows(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .focusWindow(requestID, identity):
            await handleFocusWindow(requestID: requestID, identity: identity, sessionID: sessionID, on: host)
            return true
        case let .requestSurfaceSync(requestID):
            await handleRequestSurfaceSync(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .setMacCursorShown(isShown):
            await showMacCursor(isShown)
            return true
        case let .setOnlyThisDisplay(requestID, isOn):
            await handleSetOnlyThisDisplay(requestID: requestID, isOn: isOn, sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func showMacCursor(_ isShown: Bool) async {
        forgetPointerNotice()
        await captureCoordinator.setShowsCursor(isShown) { [weak self] error in
            await self?.reportCursorUpdateFailure(error)
        }
    }

    func forgetPointerNotice() {
        if lastError == .pointerChangeRefused {
            lastError = nil
        }
    }

    private func reportCursorUpdateFailure(_ error: CaptureError) {
        guard activeSessionID != nil else {
            return
        }
        let notice = HostErrorNotice.pointerChangeRefused
        lastError = HostErrorNotice(area: notice.area, message: notice.message, cause: error)
    }
}
