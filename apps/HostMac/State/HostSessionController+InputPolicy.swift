import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

struct PendingInputPolicyNotification {
    let epoch: UInt64
    let sessionID: UUID
    let advertisedInputEnabled: Bool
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

    func setViewOnly(_ enabled: Bool) async {
        if !enabled, isForcedViewOnly {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
            isViewOnly = true
            notifyBadgeObserver()
            return
        }
        if enabled {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
        }
        isViewOnly = enabled
        notifyBadgeObserver()
        let viewOnlySessionID = activeSessionID
        let revokedGrant: DetachedFileWriteGrant?
        if enabled {
            revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: viewOnlySessionID)
        } else {
            revokedGrant = nil
            refreshFileWriteAuthorityGate()
            refreshCareAuthorityGate()
        }
        var notification: PendingInputPolicyNotification?
        await enqueueInputPolicyUpdate { [weak self] epoch in
            guard let self else {
                return
            }
            notification = await self.applyInteractivePolicy(
                enabled: !enabled,
                epoch: epoch,
                releaseReason: enabled ? .viewOnlyEnabled : nil,
                notifyClient: true
            )
        }
        await sendInputPolicyNotification(notification)
        if enabled, let revokedGrant, revokedGrant.gate != nil {
            await finishRevokedFileTransfer(
                forSession: viewOnlySessionID,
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
    ) async -> PendingInputPolicyNotification? {
        let targetSessionID = activeSessionID
        if enabled {
            await enableInteractivePolicy(for: targetSessionID, epoch: epoch)
        } else {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
            await disableInteractivePolicy(for: targetSessionID, epoch: epoch, releaseReason: releaseReason)
        }
        guard inputPolicyEpoch == epoch else {
            return nil
        }
        notifyBadgeObserver()
        guard notifyClient,
              activeSessionWelcomeSent,
              let targetSessionID,
              activeSessionID == targetSessionID
        else {
            return nil
        }
        return PendingInputPolicyNotification(
            epoch: epoch,
            sessionID: targetSessionID,
            advertisedInputEnabled: enabled && advertisedInputPolicyEnabled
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
        surfaceState.lastAdvertisedInputEnabled = notification.advertisedInputEnabled
        try? await sessionArbiter?.sendFrame(frame, forSession: notification.sessionID)
    }

    func applyExplicitPermissionCheck(releaseHeldInputsOnLoss: Bool) async {
        let accessibilityTrusted = accessibilityChecker.isAccessibilityTrusted()
        let screenGranted = screenRecordingChecker.isScreenRecordingGranted()
        screenRecordingPermission = screenGranted ? .allowed : .notAllowed

        if accessibilityTrusted {
            let wasForced = isForcedViewOnly
            isForcedViewOnly = false
            refreshFileWriteAuthorityGate()
            refreshCareAuthorityGate()
            accessibilityPermission = .allowed
            notifyBadgeObserver()
            var notification: PendingInputPolicyNotification?
            await enqueueInputPolicyUpdate(supersedesPrevious: wasForced) { [weak self] epoch in
                guard let self else {
                    return
                }
                await self.inputEngine.flushPendingReleasesIfTrusted()
                guard self.inputPolicyEpoch == epoch, wasForced else {
                    return
                }
                notification = await self.applyInteractivePolicy(
                    enabled: !self.isViewOnly && !self.isForcedViewOnly,
                    epoch: epoch,
                    releaseReason: self.isViewOnly ? .viewOnlyEnabled : nil,
                    notifyClient: true
                )
            }
            await sendInputPolicyNotification(notification)
        } else {
            power.sleepGate.disarm()
            disarmAndClearCareState(reason: .refusedViewOnly)
            isForcedViewOnly = true
            isViewOnly = true
            accessibilityPermission = .notAllowed
            notifyBadgeObserver()
            let forcedSessionID = activeSessionID
            let revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: forcedSessionID)
            var notification: PendingInputPolicyNotification?
            await enqueueInputPolicyUpdate { [weak self] epoch in
                guard let self else {
                    return
                }
                notification = await self.applyInteractivePolicy(
                    enabled: false,
                    epoch: epoch,
                    releaseReason: releaseHeldInputsOnLoss ? .permissionRevoked : nil,
                    notifyClient: releaseHeldInputsOnLoss
                )
            }
            await sendInputPolicyNotification(notification)
            if revokedGrant.gate != nil {
                await finishRevokedFileTransfer(
                    forSession: forcedSessionID,
                    failure: .viewOnly,
                    notifyClient: true,
                    revokedGrant: revokedGrant
                )
            }
        }
    }

    func syncStableSessionInputState(for sessionID: UUID, on host: HostSessionArbiter) async -> Bool? {
        while activeSessionID == sessionID {
            let targetInputEnabled = hasReadySurface && !isViewOnly && !isForcedViewOnly
            await syncSessionInputState(targetInputEnabled, for: sessionID, on: host)
            guard activeSessionID == sessionID else {
                return nil
            }
            let latestInputEnabled = hasReadySurface && !isViewOnly && !isForcedViewOnly
            if latestInputEnabled == targetInputEnabled {
                return latestInputEnabled
            }
        }
        return nil
    }

    func syncSessionInputState(_ enabled: Bool, for sessionID: UUID, on host: HostSessionArbiter) async {
        if enabled {
            try? await host.setInputEnabled(true, forSession: sessionID)
            guard activeSessionID == sessionID, !isViewOnly, !isForcedViewOnly, hasReadySurface else {
                return
            }
            await inputEngine.setInputEnabled(true, forSession: sessionID)
        } else {
            await inputEngine.setInputEnabled(false, forSession: sessionID)
            guard activeSessionID == sessionID else {
                return
            }
            try? await host.setInputEnabled(false, forSession: sessionID)
        }
    }

    private func enableInteractivePolicy(for targetSessionID: UUID?, epoch: UInt64) async {
        await sessionArbiter?.setDefaultInputEnabled(true)
        guard inputPolicyEpoch == epoch, let targetSessionID, activeSessionID == targetSessionID else {
            return
        }
        let sessionInputEnabled = !isViewOnly && !isForcedViewOnly && hasReadySurface
        try? await sessionArbiter?.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
        guard inputPolicyEpoch == epoch, activeSessionID == targetSessionID else {
            return
        }
        await inputEngine.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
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
