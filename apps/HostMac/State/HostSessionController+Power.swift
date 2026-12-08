import CoreProtocol
import Foundation
import NetworkAdapters

struct HostPowerState {
    let services: HostPowerServices
    let sessionHold: HostSessionHold
    let powerControlPort: any HostPowerControlPort
    let resourceSampler: any HostResourceSampling
    var sleepInFlightSessionID: UUID?
    var resourceWatchSessionID: UUID?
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

private func sleepPowerClock<C: Clock>(on clock: C, duration: Duration) async throws where C.Duration == Duration {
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
        stopResourceWatch(for: sessionID)
        sessionHold.releaseAll(for: sessionID)
    }

    func releaseAllSessionHolds() {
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
        guard power.powerControlPort.lockScreen() else {
            await sendPowerResult(requestID: requestID, action: .lock, status: .failed, sessionID: sessionID, on: host)
            return
        }
        let locked = await awaitScreenLocked(sessionID: sessionID)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if locked {
            releaseSessionDisplayHold(for: sessionID)
            await sendPowerResult(requestID: requestID, action: .lock, status: .done, sessionID: sessionID, on: host)
        } else {
            await sendPowerResult(requestID: requestID, action: .lock, status: .failed, sessionID: sessionID, on: host)
        }
    }

    func handleSleepMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard power.sleepInFlightSessionID != sessionID, let allowed = await verifyPowerActionAllowed(
                  action: .sleep,
                  requestID: requestID,
                  sessionID: sessionID,
                  on: host
              ), allowed, power.sleepInFlightSessionID != sessionID, isHosting, activeSessionID == sessionID,
              activeSessionWelcomeSent, !isViewOnly, !isForcedViewOnly else {
            return
        }
        guard power.powerControlPort.canSleepSystem() else {
            await sendPowerResult(requestID: requestID, action: .sleep, status: .failed, sessionID: sessionID, on: host)
            return
        }
        power.sleepInFlightSessionID = sessionID
        defer {
            if power.sleepInFlightSessionID == sessionID {
                power.sleepInFlightSessionID = nil
            }
        }
        let hadSystemHold = sessionHold.hasSystemHold(for: sessionID)
        let hadDisplayHold = sessionHold.hasDisplayHold(for: sessionID)
        sessionHold.releaseAll(for: sessionID)
        guard power.powerControlPort.sleepSystem() else {
            if hadSystemHold || hadDisplayHold {
                acquireSessionHold(for: sessionID, includeSystem: hadSystemHold, includeDisplay: hadDisplayHold)
            }
            await sendPowerResult(requestID: requestID, action: .sleep, status: .failed, sessionID: sessionID, on: host)
            return
        }
        stopResourceWatch(for: sessionID)
        stopTunnelCongestionSampler()
        await sendPowerResult(requestID: requestID, action: .sleep, status: .done, sessionID: sessionID, on: host)
        await host.endActiveSession(sessionID: sessionID, reason: .hostSleeping)
        if activeSessionID == sessionID {
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
    }

    private func verifyPowerActionAllowed(
        action: PowerActionKind,
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool? {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return nil
        }
        if isViewOnly || isForcedViewOnly {
            await sendPowerResult(
                requestID: requestID,
                action: action,
                status: .refusedViewOnly,
                sessionID: sessionID,
                on: host
            )
            return false
        }
        let phase = await host.sessionPhase(for: sessionID)
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return nil
        }
        guard !isViewOnly, !isForcedViewOnly, case .active(_, inputEnabled: true, _) = phase else {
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
        await sendControl(
            .powerActionResult(PowerActionResult(requestID: requestID, action: action, status: status)),
            sessionID: sessionID,
            on: host
        )
    }
}
