import CoreProtocol
import Foundation
import NetworkAdapters

struct HostPowerState {
    let services: HostPowerServices
    let sessionHold: HostSessionHold
    let powerControlPort: any HostPowerControlPort
    let resourceSampler: any HostResourceSampling
    let sleepGate = HostSleepGate()
    var sleepInFlightSessionID: UUID?
    var shortPowerSleepOwnerID: UUID?
    var resourceWatchSessionID: UUID?

    var isAnySleepInFlight: Bool {
        sleepInFlightSessionID != nil || shortPowerSleepOwnerID != nil
    }

    var isLocked: Bool {
        powerControlPort.isScreenLocked()
    }

    var resourceWatchEpoch: UInt64 = 0
    var resourceWatchTask: Task<Void, Never>?

    init(services: HostPowerServices = HostPowerServices(), enableBonjour: Bool = false) {
        self.services = services
        let assertionPort: any PowerAssertionPort = services.assertionPort
            ?? (enableBonjour ? IOKitPowerAssertionPort() : NoOpPowerAssertionPort())
        sessionHold = HostSessionHold(port: assertionPort)
        powerControlPort = services.powerControlPort
            ?? (enableBonjour ? SystemHostPowerControlPort() : NoOpHostPowerControlPort())
        resourceSampler = services.resourceSampler
            ?? (enableBonjour ? SystemHostResourceSampler() : StaticHostResourceSampler(snapshot: nil))
    }
}

func sleepPowerClock<C: Clock>(on clock: C, duration: Duration) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension HostSessionController {
    var sessionHold: HostSessionHold {
        power.sessionHold
    }

    func acquireSessionHold(for sessionID: UUID, includeSystem: Bool = true, includeDisplay: Bool = true) {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        sessionHold.acquire(for: sessionID, includeSystem: includeSystem, includeDisplay: includeDisplay)
    }

    func releaseSessionDisplayHold(for sessionID: UUID) {
        sessionHold.releaseDisplayHold(for: sessionID)
    }

    func releaseSessionHold(for sessionID: UUID) {
        power.sleepGate.disarm(ifMatching: sessionID)
        stopResourceWatch(for: sessionID)
        sessionHold.releaseAll(for: sessionID)
    }

    func releaseAllSessionHolds() {
        power.sleepGate.disarm()
        stopResourceWatch(for: nil)
        sessionHold.releaseAllSessions()
        power.sleepInFlightSessionID = nil
    }

    func handlePowerAndResourceControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .lockMac(requestID):
            await handleLockMac(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .sleepMac(requestID):
            await handleSleepMac(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .setResourceWatch(enabled):
            await handleSetResourceWatch(enabled: enabled, sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func handleLockMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let allowed = await verifyPowerActionAllowed(
            action: .lock,
            requestID: requestID,
            sessionID: sessionID,
            on: host
        ), allowed else {
            return
        }
        await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        guard let stillAllowed = await verifyPowerActionAllowed(
            action: .lock,
            requestID: requestID,
            sessionID: sessionID,
            on: host
        ), stillAllowed else {
            return
        }
        guard power.powerControlPort.lockScreen() else {
            await sendPowerResult(requestID: requestID, action: .lock, status: .failed, sessionID: sessionID, on: host)
            return
        }
        let locked = await awaitScreenLocked(sessionID: sessionID)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if locked {
            await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
            guard isHosting, activeSessionID == sessionID else {
                return
            }
            releaseSessionDisplayHold(for: sessionID)
            await sendPowerResult(requestID: requestID, action: .lock, status: .done, sessionID: sessionID, on: host)
            await sendHostLockStateIfNegotiated(sessionID: sessionID, on: host)
        } else {
            await sendPowerResult(requestID: requestID, action: .lock, status: .failed, sessionID: sessionID, on: host)
        }
    }

    func handleSleepMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard !power.isAnySleepInFlight,
              let allowed = await verifyPowerActionAllowed(
                  action: .sleep,
                  requestID: requestID,
                  sessionID: sessionID,
                  on: host
              ),
              allowed,
              canExecuteSleepSynchronously(for: sessionID)
        else {
            return
        }
        guard power.powerControlPort.canSleepSystem() else {
            await sendPowerResult(requestID: requestID, action: .sleep, status: .failed, sessionID: sessionID, on: host)
            return
        }
        power.sleepInFlightSessionID = sessionID
        power.sleepGate.arm(sessionID: sessionID)
        defer {
            power.sleepGate.disarm(ifMatching: sessionID)
            if power.sleepInFlightSessionID == sessionID {
                power.sleepInFlightSessionID = nil
            }
        }
        let priorHolds = (
            system: sessionHold.hasSystemHold(for: sessionID),
            display: sessionHold.hasDisplayHold(for: sessionID)
        )
        sessionHold.releaseAll(for: sessionID)
        let outcome = await performAuthorizedSleep(sessionID: sessionID, on: host)
        guard await finalizeSleepOutcome(
            outcome,
            requestID: requestID,
            sessionID: sessionID,
            priorHolds: priorHolds,
            on: host
        ) else {
            return
        }
        stopResourceWatch(for: sessionID)
        if activeSessionID == sessionID {
            stopTunnelCongestionSampler()
        }
        await sendPowerResult(requestID: requestID, action: .sleep, status: .done, sessionID: sessionID, on: host)
        await host.endActiveSession(sessionID: sessionID, reason: .hostSleeping)
        if activeSessionID == sessionID {
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
    }

    private func performAuthorizedSleep(
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> ActiveSessionSleepOutcome {
        let gate = power.sleepGate
        let port = power.powerControlPort
        let checker = accessibilityChecker
        let outcome = await host.tryPerformSleepForActiveSession(
            sessionID: sessionID,
            performIfAuthorized: {
                guard checker.isAccessibilityTrusted() else {
                    gate.disarm(ifMatching: sessionID)
                    return nil
                }
                return gate.runIfArmed(for: sessionID) {
                    port.sleepSystem()
                }
            }
        )
        if case .hostDisarmed = outcome {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        return outcome
    }

    private func canExecuteSleepSynchronously(for sessionID: UUID) -> Bool {
        !power.isAnySleepInFlight
            && isHosting
            && activeSessionID == sessionID
            && activeSessionWelcomeSent
            && !isViewOnly
            && !isForcedViewOnly
    }

    private func finalizeSleepOutcome(
        _ outcome: ActiveSessionSleepOutcome,
        requestID: UUID,
        sessionID: UUID,
        priorHolds: (system: Bool, display: Bool),
        on host: HostSessionArbiter
    ) async -> Bool {
        switch outcome {
        case .sleepAccepted:
            return true
        case .sleepRejected:
            if isHosting, activeSessionID == sessionID, activeSessionWelcomeSent,
               priorHolds.system || priorHolds.display {
                acquireSessionHold(for: sessionID, includeSystem: priorHolds.system, includeDisplay: priorHolds.display)
            }
            await sendPowerResult(requestID: requestID, action: .sleep, status: .failed, sessionID: sessionID, on: host)
            return false
        case .sessionUnavailable:
            return false
        case .inputDisabled, .hostDisarmed:
            if isHosting, activeSessionID == sessionID, activeSessionWelcomeSent {
                if priorHolds.system || priorHolds.display {
                    acquireSessionHold(
                        for: sessionID,
                        includeSystem: priorHolds.system,
                        includeDisplay: priorHolds.display
                    )
                }
                await sendPowerResult(
                    requestID: requestID,
                    action: .sleep,
                    status: .refusedViewOnly,
                    sessionID: sessionID,
                    on: host
                )
            }
            return false
        }
    }

    private func verifyPowerActionAllowed(
        action: PowerActionKind,
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool? {
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: true) {
        case .sessionUnavailable:
            return nil
        case .refusedViewOnly:
            await sendPowerResult(
                requestID: requestID,
                action: action,
                status: .refusedViewOnly,
                sessionID: sessionID,
                on: host
            )
            return false
        case .allowed:
            break
        }
        guard let phase = await host.resolvedSessionPhase(for: sessionID) else {
            return nil
        }
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: true) {
        case .sessionUnavailable:
            return nil
        case .refusedViewOnly:
            await sendPowerResult(
                requestID: requestID,
                action: action,
                status: .refusedViewOnly,
                sessionID: sessionID,
                on: host
            )
            return false
        case .allowed:
            guard case .active(_, inputEnabled: true, _) = phase else {
                await sendPowerResult(
                    requestID: requestID,
                    action: action,
                    status: .refusedViewOnly,
                    sessionID: sessionID,
                    on: host
                )
                return false
            }
            return true
        }
    }

    private func awaitScreenLocked(sessionID: UUID) async -> Bool {
        if power.powerControlPort.isScreenLocked() {
            return true
        }
        let maxAttempts = max(1, power.services.lockPollAttempts)
        for _ in 0 ..< maxAttempts {
            guard isHosting, activeSessionID == sessionID else {
                return false
            }
            try? await sleepPowerClock(on: power.services.powerClock, duration: power.services.lockPollInterval)
            if power.powerControlPort.isScreenLocked() {
                return true
            }
        }
        return false
    }

    private func sendPowerResult(
        requestID: UUID,
        action: PowerActionKind,
        status: PowerActionStatus,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let payload = try? ControlMessage.powerActionResult(
                  PowerActionResult(requestID: requestID, action: action, status: status)
              ).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        try? await host.sendFrameAfterPendingReconnect(frame, forSession: sessionID)
    }
}
