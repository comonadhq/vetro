import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization

final class InteractivePolicyMirror: Sendable {
    private let allowed = Mutex(true)

    func setAllowed(_ value: Bool) {
        allowed.withLock { $0 = value }
    }

    func isAllowed() -> Bool {
        allowed.withLock { $0 }
    }

    func withPolicyLock(_ body: (Bool) -> Void) {
        allowed.withLock { current in
            body(current)
        }
    }
}

final class WelcomeFrameGate: Sendable {
    private struct GateState {
        var welcomeSent = false
        var waitingForKeyframe = true
        var droppedBeforeWelcome = false
        var isClosed = false
    }

    private let state = Mutex<GateState>(GateState())

    var hasSentPicture: Bool {
        state.withLock { !$0.waitingForKeyframe }
    }

    func shouldForwardPacket(isKeyframe: Bool) -> Bool {
        state.withLock { current in
            guard !current.isClosed else {
                return false
            }
            guard current.welcomeSent else {
                current.droppedBeforeWelcome = true
                return false
            }
            if current.waitingForKeyframe {
                guard isKeyframe else {
                    return false
                }
                current.waitingForKeyframe = false
            }
            return true
        }
    }

    func markWelcomeSent() -> Bool {
        state.withLock { current in
            current.welcomeSent = true
            return current.droppedBeforeWelcome
        }
    }

    func close() {
        state.withLock { $0.isClosed = true }
    }
}

enum InteractiveAccessDecision: Equatable, Sendable {
    case allowed
    case refusedViewOnly
    case sessionUnavailable

    @MainActor
    func then(_ next: @MainActor () async -> Self) async -> Self {
        switch self {
        case .allowed:
            await next()
        case .refusedViewOnly:
            .refusedViewOnly
        case .sessionUnavailable:
            .sessionUnavailable
        }
    }
}

extension HostSessionController {
    var isRemoteControlBlocked: Bool {
        isViewOnly || isForcedViewOnly || isRemoteInputPausedForLocalConfirmation
    }

    func applyInteractivePolicy() {
        let isAllowed = !isRemoteControlBlocked
        interactivePolicyAllowedMirror.setAllowed(isAllowed)
        updateMicrophoneBlock()
        if !isAllowed {
            power.callGate.disarmAll()
            endBlackScreens()
        }
    }

    func startHostingObservers(expectedEpoch: UInt64) async -> Bool {
        installDisplayReconfigurationObserver()
        accessibilityObserver.startObserving { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleAccessibilityPermissionChanged(expectedEpoch: expectedEpoch)
            }
        }
        unlockCoordinator.screenLockObserver.startObserving { [weak self] isLocked in
            Task { @MainActor [weak self] in
                await self?.handleObservedScreenLockChange(isLocked, expectedEpoch: expectedEpoch)
            }
        }
        power.sleepObserver.startObserving(
            beforeSleep: { [weak self] deadline in
                await self?.endSessionBeforeSystemSleep(expectedEpoch: expectedEpoch, deadline: deadline)
            },
            afterWake: { [weak self] in await self?.acceptNewSessions() }
        )
        guard hostingEpoch == expectedEpoch, isHosting else {
            stopHostingObservers()
            return false
        }
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: false, notifyClient: false)
        guard hostingEpoch == expectedEpoch, isHosting else {
            stopHostingObservers()
            return false
        }
        startMacPromptWatcher(expectedEpoch: expectedEpoch)
        return true
    }

    func stopHostingObservers() {
        stopMacPromptWatcher()
        accessibilityObserver.stopObserving()
        unlockCoordinator.screenLockObserver.stopObserving()
        power.sleepObserver.stopObserving()
        acceptNewSessions()
    }

    func handleAccessibilityPermissionChanged(expectedEpoch: UInt64? = nil) async {
        guard isHosting else {
            return
        }
        if let expectedEpoch, hostingEpoch != expectedEpoch {
            return
        }
        await applyAccessibilityStatusCheck(releaseHeldInputsOnLoss: true)
    }

    @discardableResult
    func ensureAccessibilityTrustedOrForceViewOnly(
        releaseHeldInputsOnLoss: Bool = true,
        notifyClient: Bool = true
    ) async -> Bool {
        if isForcedViewOnly {
            return false
        }
        guard accessibilityChecker.isAccessibilityTrusted() else {
            await applyAccessibilityLoss(
                releaseHeldInputsOnLoss: releaseHeldInputsOnLoss,
                notifyClient: notifyClient
            )
            return false
        }
        return true
    }

    func evaluateInteractiveAccess(
        forSession sessionID: UUID,
        requireWelcomeSent: Bool = true,
        needsPicture: Bool = true
    ) async -> InteractiveAccessDecision {
        guard isHosting, activeSessionID == sessionID, !requireWelcomeSent || activeSessionWelcomeSent else {
            return .sessionUnavailable
        }
        if isRemoteControlBlocked {
            return .refusedViewOnly
        }
        let trusted = await ensureAccessibilityTrustedOrForceViewOnly(
            releaseHeldInputsOnLoss: true,
            notifyClient: true
        )
        guard isHosting, activeSessionID == sessionID, !requireWelcomeSent || activeSessionWelcomeSent else {
            return .sessionUnavailable
        }
        guard trusted, !isRemoteControlBlocked, !needsPicture || advertisedInputPolicyEnabled else {
            return .refusedViewOnly
        }
        return .allowed
    }

    func prepareAccessibilityForHello(sessionID: UUID) async -> Bool {
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: false, notifyClient: false)
        return isHosting && activeSessionID == sessionID
    }

    func makeLiveAccessibilitySendAuthorization() -> ControlSendAuthorization {
        let checker = accessibilityChecker
        let policyAllowed = interactivePolicyAllowedMirror
        let isCurrentlyAllowed: @Sendable () -> Bool = {
            policyAllowed.isAllowed() && checker.isAccessibilityTrusted()
        }
        return ControlSendAuthorization(
            isAuthorized: isCurrentlyAllowed,
            performAuthorizedSubmit: { submit in
                var didSubmit = false
                policyAllowed.withPolicyLock { allowed in
                    guard allowed, checker.isAccessibilityTrusted() else {
                        return
                    }
                    submit()
                    didSubmit = true
                }
                return didSubmit
            },
            performSelectedSubmit: { body in
                policyAllowed.withPolicyLock { allowed in
                    body(allowed && checker.isAccessibilityTrusted())
                }
            }
        )
    }

    func sendAuthorizedWelcomeAndSurface(
        displays: [DisplayDescriptor],
        initialOutcome: SurfaceOutcome?,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool? {
        if !isViewOnly, !isForcedViewOnly, !accessibilityChecker.isAccessibilityTrusted() {
            await applyAccessibilityLoss(releaseHeldInputsOnLoss: false, notifyClient: false)
            guard isHosting, activeSessionID == sessionID else {
                return nil
            }
        }
        var welcomeInputEnabled = advertisedInputPolicyEnabled
        do {
            if welcomeInputEnabled {
                let enabledFrame = try WireFrame(
                    channel: .control,
                    payload: makeWelcomePayload(displays: displays, inputEnabled: true)
                )
                let disabledFrame = try WireFrame(
                    channel: .control,
                    payload: makeWelcomePayload(displays: displays, inputEnabled: false)
                )
                let sentEnabled = try await host.sendSelectedFrame(
                    primary: enabledFrame,
                    fallback: disabledFrame,
                    forSession: sessionID,
                    authorization: makeLiveAccessibilitySendAuthorization()
                )
                if !sentEnabled {
                    welcomeInputEnabled = false
                    if !accessibilityChecker.isAccessibilityTrusted() {
                        await applyAccessibilityLoss(releaseHeldInputsOnLoss: false, notifyClient: false)
                    }
                    guard isHosting, activeSessionID == sessionID else {
                        return nil
                    }
                }
            } else {
                let disabledFrame = try WireFrame(
                    channel: .control,
                    payload: makeWelcomePayload(displays: displays, inputEnabled: false)
                )
                try await host.sendFrame(disabledFrame, forSession: sessionID)
            }
            if let initialOutcome {
                let surfacePayload = try ControlMessage.surfaceChanged(initialOutcome).encode()
                try await host.sendFrame(WireFrame(channel: .control, payload: surfacePayload), forSession: sessionID)
            }
            return welcomeInputEnabled
        } catch {
            await handleWelcomeFailure(error, for: sessionID, on: host)
            return nil
        }
    }

    func finalizeHelloAuthorityAndInputPolicy(
        sessionID: UUID,
        welcomeGate: WelcomeFrameGate,
        on host: HostSessionArbiter
    ) async {
        let stillTrusted = isForcedViewOnly || accessibilityChecker.isAccessibilityTrusted()
        if stillTrusted {
            refreshFileWriteAuthorityGate()
            refreshCareAuthorityGate()
            refreshRemoteUpdateAuthorityGate()
        } else {
            _ = markForcedViewOnlySynchronously()
        }
        if welcomeGate.markWelcomeSent() {
            await captureCoordinator.requestKeyframe(ownerID: sessionID)
        }
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if !stillTrusted {
            await applyAccessibilityLoss(releaseHeldInputsOnLoss: false, notifyClient: true)
        } else {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: false, notifyClient: true)
        }
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        await publishAdvertisedInputPolicyIfChanged(forSession: sessionID, on: host)
    }

    func publishAdvertisedInputPolicyIfChanged(forSession sessionID: UUID, on host: HostSessionArbiter) async {
        let advertised = advertisedInputPolicyEnabled
        guard surfaceState.lastAdvertisedInputEnabled != advertised,
              let payload = try? ControlMessage.setInputEnabled(advertised).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        if advertised {
            guard let disablePayload = try? ControlMessage.setInputEnabled(false).encode(),
                  let disableFrame = try? WireFrame(channel: .control, payload: disablePayload),
                  let sentEnabled = try? await host.sendSelectedFrame(
                      primary: frame,
                      fallback: disableFrame,
                      forSession: sessionID,
                      authorization: makeLiveAccessibilitySendAuthorization()
                  ) else {
                return
            }
            surfaceState.lastAdvertisedInputEnabled = sentEnabled
            if !sentEnabled, !accessibilityChecker.isAccessibilityTrusted() {
                await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: false)
            }
        } else {
            surfaceState.lastAdvertisedInputEnabled = false
            try? await host.sendFrame(frame, forSession: sessionID)
        }
    }

    private func makeWelcomePayload(displays: [DisplayDescriptor], inputEnabled: Bool) throws -> Data {
        try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: hostDisplayName,
                displays: displays,
                inputEnabled: inputEnabled,
                features: localProtocolFeatures
            )
        ).encode()
    }
}
