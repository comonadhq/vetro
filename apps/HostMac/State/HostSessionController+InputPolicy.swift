import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

struct PendingInputPolicyNotification {
    let epoch: UInt64
    let sessionID: UUID
    let advertisedInputEnabled: Bool
}

struct InputPolicyExecutionResult {
    let notification: PendingInputPolicyNotification?
    let revokedSessionID: UUID?
    let revokedGrant: DetachedFileWriteGrant?
}

struct SessionInputSyncResult {
    let inputEnabled: Bool?
    let revokedSessionID: UUID?
    let revokedGrant: DetachedFileWriteGrant?
}

enum HostPermissionStatus: Equatable, Sendable {
    case unchecked
    case allowed
    case notAllowed
}

extension HostSessionController {
    var screenRecordingBannerMessage: String? {
        screenRecordingPermission == .notAllowed
            ? "Screen Recording permission is required to stream macOS displays."
            : nil
    }

    var accessibilityBannerMessage: String? {
        accessibilityPermission == .notAllowed
            ? "Accessibility permission is missing. Vetro for Mac is in forced view-only mode."
            : nil
    }

    @discardableResult
    func markForcedViewOnlySynchronously() -> (sessionID: UUID?, revokedGrant: DetachedFileWriteGrant) {
        power.sleepGate.disarm()
        disarmAndClearCareState(reason: .refusedViewOnly)
        disarmAndCancelRemoteUpdate(notifyReason: .viewOnlyDenied)
        isForcedViewOnly = true
        isViewOnly = true
        accessibilityPermission = .notAllowed
        notifyBadgeObserver()
        let forcedSessionID = activeSessionID
        let revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: forcedSessionID)
        return (forcedSessionID, revokedGrant)
    }

    func setViewOnly(_ enabled: Bool) async {
        if !enabled {
            let trusted = await ensureAccessibilityTrustedOrForceViewOnly(
                releaseHeldInputsOnLoss: true,
                notifyClient: true
            )
            if !trusted || isForcedViewOnly {
                power.sleepGate.disarm()
                disarmAndClearCareState(reason: .refusedViewOnly)
                disarmAndCancelRemoteUpdate(notifyReason: .viewOnlyDenied)
                isViewOnly = true
                notifyBadgeObserver()
                return
            }
        }
        if enabled {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
            disarmAndCancelRemoteUpdate(notifyReason: .viewOnlyDenied)
        }
        isViewOnly = enabled
        notifyBadgeObserver()
        let viewOnlySessionID = activeSessionID
        var revokedSessionID = viewOnlySessionID
        var revokedGrant: DetachedFileWriteGrant?
        if enabled {
            revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: viewOnlySessionID)
        } else {
            refreshFileWriteAuthorityGate()
            refreshCareAuthorityGate()
            refreshRemoteUpdateAuthorityGate()
        }
        var execution = InputPolicyExecutionResult(notification: nil, revokedSessionID: nil, revokedGrant: nil)
        await enqueueInputPolicyUpdate { [weak self] epoch in
            guard let self else {
                return
            }
            execution = await self.applyInteractivePolicy(
                enabled: !enabled,
                epoch: epoch,
                releaseReason: enabled ? .viewOnlyEnabled : nil,
                notifyClient: true
            )
        }
        await sendInputPolicyNotification(execution.notification)
        if let inlineGrant = execution.revokedGrant, inlineGrant.gate != nil {
            revokedSessionID = execution.revokedSessionID
            revokedGrant = inlineGrant
        }
        if let revokedGrant, revokedGrant.gate != nil {
            await finishRevokedFileTransfer(
                forSession: revokedSessionID,
                failure: .viewOnly,
                notifyClient: true,
                revokedGrant: revokedGrant
            )
        }
    }

    func recheckPermissions() async {
        recheckGestureShortcuts()
        await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
    }

    func enqueueInputPolicyUpdate(
        supersedesPrevious: Bool = true,
        _ operation: @escaping @MainActor (UInt64) async -> Void
    ) async {
        if supersedesPrevious {
            inputPolicyEpoch &+= 1
        }
        let epoch = inputPolicyEpoch
        let previousTask = inputPolicyTask
        let nextTask = Task { @MainActor in
            await previousTask?.value
            guard inputPolicyEpoch == epoch else {
                return
            }
            await operation(epoch)
        }
        inputPolicyTask = nextTask
        await nextTask.value
    }

    func serializeOnInputPolicyQueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previousTask = inputPolicyTask
        let nextTask = Task { @MainActor in
            await previousTask?.value
            await operation()
        }
        inputPolicyTask = nextTask
        await nextTask.value
    }

    func endSessionSerialized(_ sessionID: UUID?, reason: InputReleaseReason) async {
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self else {
                return
            }
            await self.inputEngine.endSession(sessionID, reason: reason)
        }
    }

    func applyInteractivePolicy(
        enabled: Bool,
        epoch: UInt64,
        releaseReason: InputReleaseReason?,
        notifyClient: Bool
    ) async -> InputPolicyExecutionResult {
        let targetSessionID = activeSessionID
        var inlineRevokedSessionID: UUID?
        var inlineRevokedGrant: DetachedFileWriteGrant?
        var effectiveEnabled = enabled
        if enabled {
            if let loss = await enableInteractivePolicy(for: targetSessionID, epoch: epoch) {
                inlineRevokedSessionID = loss.sessionID
                inlineRevokedGrant = loss.revokedGrant
                effectiveEnabled = false
            }
        } else {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
            disarmAndCancelRemoteUpdate(notifyReason: .viewOnlyDenied)
            await disableInteractivePolicy(for: targetSessionID, epoch: epoch, releaseReason: releaseReason)
        }
        guard inputPolicyEpoch == epoch else {
            return InputPolicyExecutionResult(
                notification: nil,
                revokedSessionID: inlineRevokedSessionID,
                revokedGrant: inlineRevokedGrant
            )
        }
        notifyBadgeObserver()
        let notification: PendingInputPolicyNotification? = if notifyClient,
                                                               activeSessionWelcomeSent,
                                                               let targetSessionID,
                                                               activeSessionID == targetSessionID {
            PendingInputPolicyNotification(
                epoch: epoch,
                sessionID: targetSessionID,
                advertisedInputEnabled: effectiveEnabled && advertisedInputPolicyEnabled
            )
        } else {
            nil
        }
        return InputPolicyExecutionResult(
            notification: notification,
            revokedSessionID: inlineRevokedSessionID,
            revokedGrant: inlineRevokedGrant
        )
    }

    func sendInputPolicyNotification(_ notification: PendingInputPolicyNotification?) async {
        guard let notification,
              inputPolicyEpoch == notification.epoch,
              activeSessionWelcomeSent,
              activeSessionID == notification.sessionID,
              let payload = try? ControlMessage.setInputEnabled(notification.advertisedInputEnabled).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        if notification.advertisedInputEnabled {
            guard let disablePayload = try? ControlMessage.setInputEnabled(false).encode(),
                  let disableFrame = try? WireFrame(channel: .control, payload: disablePayload),
                  let sentEnabled = try? await sessionArbiter?.sendSelectedFrame(
                      primary: frame,
                      fallback: disableFrame,
                      forSession: notification.sessionID,
                      authorization: makeLiveAccessibilitySendAuthorization()
                  )
            else {
                return
            }
            surfaceState.lastAdvertisedInputEnabled = sentEnabled
            if !sentEnabled, isHosting, activeSessionID == notification.sessionID,
               !accessibilityChecker.isAccessibilityTrusted() {
                await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: false)
            }
        } else {
            surfaceState.lastAdvertisedInputEnabled = false
            try? await sessionArbiter?.sendFrame(frame, forSession: notification.sessionID)
        }
    }

    func applyExplicitPermissionCheck(releaseHeldInputsOnLoss: Bool) async {
        let screenGranted = screenRecordingChecker.isScreenRecordingGranted()
        screenRecordingPermission = screenGranted ? .allowed : .notAllowed
        await applyAccessibilityStatusCheck(releaseHeldInputsOnLoss: releaseHeldInputsOnLoss)
    }

    func applyAccessibilityStatusCheck(releaseHeldInputsOnLoss: Bool) async {
        if accessibilityChecker.isAccessibilityTrusted() {
            let wasForced = isForcedViewOnly
            isForcedViewOnly = false
            refreshFileWriteAuthorityGate()
            refreshCareAuthorityGate()
            refreshRemoteUpdateAuthorityGate()
            accessibilityPermission = .allowed
            notifyBadgeObserver()
            var execution = InputPolicyExecutionResult(notification: nil, revokedSessionID: nil, revokedGrant: nil)
            await enqueueInputPolicyUpdate(supersedesPrevious: wasForced) { [weak self] epoch in
                guard let self else {
                    return
                }
                await self.inputEngine.flushPendingReleasesIfTrusted()
                guard self.inputPolicyEpoch == epoch, wasForced else {
                    return
                }
                execution = await self.applyInteractivePolicy(
                    enabled: !self.isViewOnly && !self.isForcedViewOnly,
                    epoch: epoch,
                    releaseReason: self.isViewOnly ? .viewOnlyEnabled : nil,
                    notifyClient: true
                )
            }
            await sendInputPolicyNotification(execution.notification)
            if let grant = execution.revokedGrant, grant.gate != nil {
                await finishRevokedFileTransfer(
                    forSession: execution.revokedSessionID,
                    failure: .viewOnly,
                    notifyClient: true,
                    revokedGrant: grant
                )
            }
        } else {
            await applyAccessibilityLoss(
                releaseHeldInputsOnLoss: releaseHeldInputsOnLoss,
                notifyClient: releaseHeldInputsOnLoss
            )
        }
    }

    func applyAccessibilityLoss(releaseHeldInputsOnLoss: Bool, notifyClient: Bool) async {
        let (forcedSessionID, revokedGrant) = markForcedViewOnlySynchronously()
        var execution = InputPolicyExecutionResult(notification: nil, revokedSessionID: nil, revokedGrant: nil)
        await enqueueInputPolicyUpdate { [weak self] epoch in
            guard let self else {
                return
            }
            execution = await self.applyInteractivePolicy(
                enabled: false,
                epoch: epoch,
                releaseReason: releaseHeldInputsOnLoss ? .permissionRevoked : nil,
                notifyClient: notifyClient
            )
        }
        await sendInputPolicyNotification(execution.notification)
        if revokedGrant.gate != nil {
            await finishRevokedFileTransfer(
                forSession: forcedSessionID,
                failure: .viewOnly,
                notifyClient: true,
                revokedGrant: revokedGrant
            )
        }
    }

    func finishInlineRevokedTransfer(from syncResult: SessionInputSyncResult, notifyClient: Bool) async {
        guard let grant = syncResult.revokedGrant, grant.gate != nil else {
            return
        }
        await finishRevokedFileTransfer(
            forSession: syncResult.revokedSessionID,
            failure: .viewOnly,
            notifyClient: notifyClient,
            revokedGrant: grant
        )
    }

    func syncStableSessionInputState(for sessionID: UUID, on host: HostSessionArbiter) async -> SessionInputSyncResult {
        var revokedSessionID: UUID?
        var revokedGrant: DetachedFileWriteGrant?
        while activeSessionID == sessionID {
            var targetInputEnabled = hasReadySurface && !isViewOnly && !isForcedViewOnly
            if targetInputEnabled, !accessibilityChecker.isAccessibilityTrusted() {
                let loss = markForcedViewOnlySynchronously()
                if loss.revokedGrant.gate != nil {
                    revokedSessionID = loss.sessionID
                    revokedGrant = loss.revokedGrant
                }
                targetInputEnabled = false
                await host.setDefaultInputEnabled(false)
            }
            await syncSessionInputState(targetInputEnabled, for: sessionID, on: host)
            guard activeSessionID == sessionID else {
                return SessionInputSyncResult(
                    inputEnabled: nil,
                    revokedSessionID: revokedSessionID,
                    revokedGrant: revokedGrant
                )
            }
            var latestInputEnabled = hasReadySurface && !isViewOnly && !isForcedViewOnly
            if latestInputEnabled, !accessibilityChecker.isAccessibilityTrusted() {
                let loss = markForcedViewOnlySynchronously()
                if loss.revokedGrant.gate != nil {
                    revokedSessionID = loss.sessionID
                    revokedGrant = loss.revokedGrant
                }
                latestInputEnabled = false
                await host.setDefaultInputEnabled(false)
            }
            if latestInputEnabled == targetInputEnabled {
                return SessionInputSyncResult(
                    inputEnabled: latestInputEnabled,
                    revokedSessionID: revokedSessionID,
                    revokedGrant: revokedGrant
                )
            }
        }
        return SessionInputSyncResult(
            inputEnabled: nil,
            revokedSessionID: revokedSessionID,
            revokedGrant: revokedGrant
        )
    }

    func syncSessionInputState(_ enabled: Bool, for sessionID: UUID, on host: HostSessionArbiter) async {
        if enabled {
            guard accessibilityChecker.isAccessibilityTrusted() else {
                return
            }
            try? await host.setInputEnabled(true, forSession: sessionID)
            guard activeSessionID == sessionID, !isViewOnly, !isForcedViewOnly, hasReadySurface,
                  accessibilityChecker.isAccessibilityTrusted() else {
                return
            }
            await inputEngine.setInputEnabled(true, forSession: sessionID)
        } else {
            await inputEngine.setInputEnabled(
                false,
                forSession: sessionID,
                releaseReason: isForcedViewOnly ? .permissionRevoked : .viewOnlyEnabled
            )
            guard activeSessionID == sessionID else {
                return
            }
            try? await host.setInputEnabled(false, forSession: sessionID)
        }
    }

    private func enableInteractivePolicy(
        for targetSessionID: UUID?,
        epoch: UInt64
    ) async -> (sessionID: UUID?, revokedGrant: DetachedFileWriteGrant)? {
        guard !isForcedViewOnly, accessibilityChecker.isAccessibilityTrusted() else {
            return await forceViewOnlyInlineOnQueue(for: targetSessionID, epoch: epoch)
        }
        await sessionArbiter?.setDefaultInputEnabled(true)
        guard inputPolicyEpoch == epoch else {
            return nil
        }
        guard !isForcedViewOnly, accessibilityChecker.isAccessibilityTrusted() else {
            return await forceViewOnlyInlineOnQueue(for: targetSessionID, epoch: epoch)
        }
        guard let targetSessionID, activeSessionID == targetSessionID else {
            return nil
        }
        let sessionInputEnabled = !isViewOnly && !isForcedViewOnly && hasReadySurface
        try? await sessionArbiter?.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
        guard inputPolicyEpoch == epoch, activeSessionID == targetSessionID else {
            return nil
        }
        if sessionInputEnabled, !accessibilityChecker.isAccessibilityTrusted() {
            return await forceViewOnlyInlineOnQueue(for: targetSessionID, epoch: epoch)
        }
        await inputEngine.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
        return nil
    }

    private func forceViewOnlyInlineOnQueue(
        for targetSessionID: UUID?,
        epoch: UInt64
    ) async -> (sessionID: UUID?, revokedGrant: DetachedFileWriteGrant) {
        let loss = markForcedViewOnlySynchronously()
        await disableInteractivePolicy(for: targetSessionID, epoch: epoch, releaseReason: .permissionRevoked)
        return loss
    }

    private func disableInteractivePolicy(
        for targetSessionID: UUID?,
        epoch: UInt64,
        releaseReason: InputReleaseReason?
    ) async {
        if let releaseReason {
            await inputEngine.setInputEnabled(
                false,
                forSession: targetSessionID,
                releaseReason: releaseReason
            )
            guard inputPolicyEpoch == epoch else {
                return
            }
        }
        await sessionArbiter?.setDefaultInputEnabled(false)
        guard inputPolicyEpoch == epoch else {
            return
        }
        if let targetSessionID, activeSessionID == targetSessionID {
            try? await sessionArbiter?.setInputEnabled(false, forSession: targetSessionID)
        }
    }
}
