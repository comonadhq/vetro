import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import VirtualDisplayRuntime

struct SleepNotice: Equatable {
    static let longestPauseOfAnAwakeMac = Duration.seconds(1)

    let id = UUID()
    let atContinuousTime: ContinuousClock.Instant
    let atAwakeTime: SuspendingClock.Instant

    init(atContinuousTime: ContinuousClock.Instant = .now, atAwakeTime: SuspendingClock.Instant = .now) {
        self.atContinuousTime = atContinuousTime
        self.atAwakeTime = atAwakeTime
    }

    var isOver: Bool {
        atContinuousTime.duration(to: .now) - atAwakeTime.duration(to: .now) > Self.longestPauseOfAnAwakeMac
    }
}

struct HostPowerState {
    let services: HostPowerServices
    let sessionHold: HostSessionHold
    let sessionEndHold: HostSessionHold
    let awakeHold: HostAwakeHold
    let source: any HostPowerSourceObserving
    let powerControlPort: any HostPowerControlPort
    let resourceSampler: any HostResourceSampling
    let sleepObserver: any HostSystemSleepObserving
    let readStatus: HostPowerServices.StatusReading
    let callGate = HostPowerCallGate()
    var sleepInFlightSessionID: UUID?
    var isQuickSleepInFlight = false
    var sleepNotice: SleepNotice?
    var quickLock: Task<PowerActionStatus?, Never>?
    var resourceWatchSessionID: UUID?
    var sessionEndTask: Task<Void, Never>?
    var unfinishedEnd: EndedSession?

    var sleepRefusal: PowerActionStatus? {
        guard sleepInFlightSessionID == nil, !isQuickSleepInFlight else {
            return .refusedNotReady
        }
        return powerControlPort.canSleepSystem() ? nil : .failed
    }

    var isLocked: Bool {
        powerControlPort.isScreenLocked()
    }

    var resourceWatchEpoch: UInt64 = 0
    var resourceWatchTask: Task<Void, Never>?

    init(
        services: HostPowerServices = HostPowerServices(),
        enableBonjour: Bool = false,
        keys: (any HIDEventInjector)? = nil
    ) {
        self.services = services
        let assertionPort: any PowerAssertionPort = services.assertionPort
            ?? (enableBonjour ? IOKitPowerAssertionPort() : NoOpPowerAssertionPort())
        sessionHold = HostSessionHold(port: assertionPort)
        sessionEndHold = HostSessionHold(port: assertionPort, assertionName: "Vetro waits to lock this Mac")
        awakeHold = HostAwakeHold(port: assertionPort)
        source = services.powerSource
            ?? (enableBonjour ? SystemPowerSourceObserver() : InertPowerSourceObserver())
        powerControlPort = services.powerControlPort
            ?? (enableBonjour ? SystemHostPowerControlPort(keys: keys) : NoOpHostPowerControlPort())
        resourceSampler = services.resourceSampler
            ?? (enableBonjour ? SystemHostResourceSampler() : StaticHostResourceSampler(snapshot: nil))
        sleepObserver = services.sleepObserver
            ?? (enableBonjour ? SystemSleepObserver() : InertSystemSleepObserver())
        let systemReading: HostPowerServices.StatusReading = { await SystemHostResourceSampler.readStatus() }
        let noReading: HostPowerServices.StatusReading = { nil }
        readStatus = services.statusReading ?? (enableBonjour ? systemReading : noReading)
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
        power.callGate.disarm(.session(sessionID))
        stopResourceWatch(for: sessionID)
        sessionHold.releaseAll(for: sessionID)
    }

    func releaseAllSessionHolds() {
        power.callGate.disarmSessions()
        stopResourceWatch(for: nil)
        sessionHold.releaseAllSessions()
        power.sleepInFlightSessionID = nil
    }

    func endSessionBeforeSystemSleep(expectedEpoch: UInt64, deadline: ContinuousClock.Instant) async {
        guard hostingEpoch == expectedEpoch, ContinuousClock.now < deadline else {
            return
        }
        refuseNewSessions()
        let message = await endActiveSessionForSleep(until: subDeadline(within: deadline))
        await lockBeforeSystemSleep()
        await message?.value
    }

    var refusesNewSessions: Bool {
        power.sleepNotice?.isOver == false
    }

    private func refuseNewSessions() {
        let notice = SleepNotice()
        power.sleepNotice = notice
        let services = power.services
        Task { [weak self] in
            try? await sleepPowerClock(on: services.powerClock, duration: services.sleepNoticeLife)
            if self?.power.sleepNotice == notice {
                self?.acceptNewSessions()
            }
        }
    }

    func acceptNewSessions() {
        power.sleepNotice = nil
    }

    func endConnection(
        ofSession sessionID: UUID?,
        reason: RevokeSessionReason,
        until deadline: ContinuousClock.Instant
    ) async {
        guard let sessionID, let sessionArbiter else {
            return
        }
        let ending = Task { await sessionArbiter.endActiveSession(sessionID: sessionID, reason: reason) }
        _ = await TeardownDeadline.wait(for: ending, until: deadline)
    }

    @discardableResult
    func endActiveSessionForSleep(until messageLimit: ContinuousClock.Instant) async -> Task<Void, Never>? {
        #if VETRO_WORD_LINE
            if ask.services.desktop.talk.phone != nil {
                ask.services.desktop.endTalk(because: .closed(.screenLocked))
            }
            ask.services.phones.ear?.end(.locked)
        #endif
        guard let arbiter = sessionArbiter else {
            return nil
        }
        let sessionID = activeSessionID
        if let sessionID {
            stopResourceWatch(for: sessionID)
            stopTunnelCongestionSampler()
        }
        let message = Task {
            if let sessionID {
                await arbiter.endActiveSession(sessionID: sessionID, reason: .hostSleeping)
            }
            if let heldID = await arbiter.activeSessionID {
                await arbiter.endActiveSession(sessionID: heldID, reason: .hostSleeping)
            }
        }
        _ = await TeardownDeadline.wait(for: message, until: messageLimit)
        if let sessionID, activeSessionID == sessionID {
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
        return message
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
        ), allowed, canStartPowerCall(for: sessionID) else {
            return
        }
        power.callGate.arm(.session(sessionID))
        defer { power.callGate.disarm(.session(sessionID)) }
        guard let status = await lockScreen(for: sessionID, on: host) else {
            return
        }
        if status == .done {
            await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
            guard isHosting, activeSessionID == sessionID else {
                return
            }
            releaseSessionDisplayHold(for: sessionID)
        }
        await sendPowerResult(requestID: requestID, action: .lock, status: status, sessionID: sessionID, on: host)
        if status == .done {
            await sendHostLockStateIfNegotiated(sessionID: sessionID, on: host)
        }
    }

    private func lockScreen(for sessionID: UUID, on host: HostSessionArbiter) async -> PowerActionStatus? {
        await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        let port = power.powerControlPort
        let status: PowerActionStatus
        switch await performPowerCall(for: sessionID, on: host, { port.lockScreen() }) {
        case .accepted:
            let isLocked = await waitForLockedScreen { isHosting && activeSessionID == sessionID }
            status = isLocked ? .done : .failed
        case .inputDisabled, .hostDisarmed:
            status = .refusedViewOnly
        case .rejected:
            status = .failed
        case .callerUnavailable:
            return nil
        }
        return isHosting && activeSessionID == sessionID ? status : nil
    }

    func waitForLockedScreen(while mayWait: () -> Bool) async -> Bool {
        let services = power.services
        for _ in 0 ..< max(1, services.lockPollAttempts) {
            if power.isLocked {
                return true
            }
            guard mayWait() else {
                return false
            }
            try? await sleepPowerClock(on: services.powerClock, duration: services.lockPollInterval)
        }
        return power.isLocked
    }

    func handleSleepMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let allowed = await verifyPowerActionAllowed(
            action: .sleep,
            requestID: requestID,
            sessionID: sessionID,
            on: host
        ), allowed, canStartPowerCall(for: sessionID) else {
            return
        }
        if let refusal = power.sleepRefusal {
            await sendPowerResult(requestID: requestID, action: .sleep, status: refusal, sessionID: sessionID, on: host)
            return
        }
        power.sleepInFlightSessionID = sessionID
        power.callGate.arm(.session(sessionID))
        defer {
            power.callGate.disarm(.session(sessionID))
            if power.sleepInFlightSessionID == sessionID {
                power.sleepInFlightSessionID = nil
            }
        }
        guard await lockBeforeSleep(requestID: requestID, sessionID: sessionID, on: host) else {
            return
        }
        let priorHolds = (
            system: sessionHold.hasSystemHold(for: sessionID),
            display: sessionHold.hasDisplayHold(for: sessionID)
        )
        sessionHold.releaseAll(for: sessionID)
        let port = power.powerControlPort
        let outcome = await performPowerCall(for: sessionID, on: host) { port.sleepLockedSystem() }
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

    private func lockBeforeSleep(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async -> Bool {
        guard !power.isLocked else {
            return true
        }
        let lock = await lockScreen(for: sessionID, on: host)
        if let lock, lock != .done {
            await sendPowerResult(requestID: requestID, action: .sleep, status: lock, sessionID: sessionID, on: host)
        }
        return lock == .done
    }

    private func performPowerCall(
        for sessionID: UUID,
        on host: HostSessionArbiter,
        _ call: @escaping @Sendable () -> Bool
    ) async -> PowerCallOutcome {
        let outcome = await host.tryPerformPowerCallForActiveSession(
            sessionID: sessionID,
            performIfAuthorized: gatedPowerCall(for: .session(sessionID), call)
        )
        if case .hostDisarmed = outcome {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        return outcome
    }

    func gatedPowerCall(
        for caller: HostPowerCaller,
        _ call: @escaping @Sendable () -> Bool
    ) -> @Sendable () -> Bool? {
        let gate = power.callGate
        let checker = accessibilityChecker
        return {
            guard checker.isAccessibilityTrusted() else {
                return nil
            }
            return gate.runIfArmed(caller, perform: call)
        }
    }

    private func canStartPowerCall(for sessionID: UUID) -> Bool {
        isHosting
            && activeSessionID == sessionID
            && activeSessionWelcomeSent
            && !isRemoteControlBlocked
    }

    private func finalizeSleepOutcome(
        _ outcome: PowerCallOutcome,
        requestID: UUID,
        sessionID: UUID,
        priorHolds: (system: Bool, display: Bool),
        on host: HostSessionArbiter
    ) async -> Bool {
        switch outcome {
        case .accepted:
            return true
        case .rejected:
            if isHosting, activeSessionID == sessionID, activeSessionWelcomeSent,
               priorHolds.system || priorHolds.display {
                acquireSessionHold(for: sessionID, includeSystem: priorHolds.system, includeDisplay: priorHolds.display)
            }
            await sendPowerResult(requestID: requestID, action: .sleep, status: .failed, sessionID: sessionID, on: host)
            return false
        case .callerUnavailable:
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
