import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("ConnectionCheckEngine Deadlines, Entitlement, and Staggered Probes")
struct ConnectionCheckEngineTests {
    @Test("ConnectionCheckEngine bounds stalled DNS resolution to route timeout and honors cancellation")
    func stalledDNSResolutionRespectsRouteTimeout() async {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                        continuation.resume(returning: ["192.168.1.20"])
                    }
                }
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in
                5
            }
        )
        let start = ContinuousClock.now
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "stalled.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.1
        )
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(500))
        #expect(result.status == .unreachable(reason: "Connection timed out."))

        let combinedEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                try? await Task.sleep(for: .milliseconds(80))
                return ["192.168.1.20"]
            },
            probeQUIC: { _, _, _, timeoutSeconds throws(NetworkAdapterError) in
                #expect(timeoutSeconds <= 0.04)
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                        continuation.resume()
                    }
                }
                return 5
            }
        )
        let combinedStart = ContinuousClock.now
        let combinedResult = await combinedEngine.diagnoseRoute(
            .localNetwork(host: "slow-then-stall.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.1
        )
        let combinedElapsed = ContinuousClock.now - combinedStart
        #expect(combinedElapsed < .milliseconds(500))
        #expect(combinedResult.status == .unreachable(reason: "Connection timed out."))
    }

    @Test("ConnectionCheckEngine resumes caller at deadline before slow synchronous cancellation handler finishes")
    func deadlineReturnsBeforeSlowSynchronousCancellationHandler() async {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await withTaskCancellationHandler {
                    try? await Task.sleep(for: .seconds(5))
                    return ["192.168.1.20"]
                } onCancel: {
                    Thread.sleep(forTimeInterval: 0.25)
                }
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in
                5
            }
        )
        let start = ContinuousClock.now
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "slow-cancel.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.05
        )
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(180))
        #expect(result.status == .unreachable(reason: "Connection timed out."))
    }

    @Test("ConnectionCheckEngine rechecks Personal entitlement before each Tailscale address probe")
    func rechecksPersonalEntitlementBeforeEachTailscaleAddressProbe() async {
        let hostKey = NoisePrivateKey().publicKey
        let hasPersonal = Mutex(true)
        let probedHosts = Mutex<[String]>([])
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "dual-ts.ts.net" ? ["100.80.12.5", "100.80.12.6"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    hasPersonal.withLock { $0 = false }
                    throw .connectionFailed("first IP unreachable")
                }
                return 4
            }
        )
        let result = await engine.diagnoseRoute(
            .tailscaleDirect(host: "dual-ts.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: { hasPersonal.withLock { $0 } },
            timeoutSeconds: 2.0
        )
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
        if case .tierRestricted = result.status {
        } else {
            Issue.record("Expected .tierRestricted after entitlement lapsed before second Tailscale IP")
        }
    }

    @Test(
        "ConnectionCheckEngine staggers multi-address probes under shared deadline without cancelling slow first probe"
    )
    func staggeredProbesAllowSlowFirstAddressToSucceedWithinSharedDeadline() async {
        let hostKey = NoisePrivateKey().publicKey
        let slowPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "slow-primary.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    do {
                        try await Task.sleep(for: .milliseconds(260))
                    } catch {
                        throw .connectionClosed
                    }
                    return 7
                }
                throw .connectionFailed("secondary down")
            }
        )
        let slowPrimaryResult = await slowPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "slow-primary.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.40
        )
        #expect(slowPrimaryResult.status == .reachable(latencyMs: 7))

        let blackholedPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "blackhole.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    do {
                        try await Task.sleep(for: .seconds(5))
                    } catch {
                        throw .connectionClosed
                    }
                    return 99
                }
                return 3
            }
        )
        let start = ContinuousClock.now
        let fallbackResult = await blackholedPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "blackhole.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 2.0
        )
        let elapsed = ContinuousClock.now - start
        #expect(fallbackResult.status == .reachable(latencyMs: 3))
        #expect(elapsed < .seconds(1))
    }

    @Test("Pending fallback entitlement check does not block first probe success")
    func pendingFallbackEntitlementDoesNotBlockFirstProbeSuccess() async {
        let hostKey = NoisePrivateKey().publicKey
        let successFirstStarted = Mutex(false)
        let successEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "100.80.12.5" {
                    successFirstStarted.withLock { $0 = true }
                    try? await Task.sleep(for: .milliseconds(320))
                    return 6
                }
                throw .connectionFailed("down")
            }
        )
        let successResult = await successEngine.diagnoseRoute(
            .tailscaleDirect(host: "slow-auth.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: {
                if successFirstStarted.withLock({ $0 }) {
                    try? await Task.sleep(for: .seconds(2))
                }
                return true
            },
            timeoutSeconds: 0.5
        )
        #expect(successResult.status == .reachable(latencyMs: 6))
    }

    @Test("Host denial settles while fallback entitlement is held and never starts second probe")
    func hostDenialSettlesWhileFallbackEntitlementIsPending() async {
        let hostKey = NoisePrivateKey().publicKey
        let denialFirstStarted = Mutex(false)
        let authEnteredGate = ProbeCheckGate()
        let authCompletedGate = ProbeCheckGate()
        let secondProbeGate = ProbeCheckGate()
        let releaseAuthLatch = UncancellableReleaseLatch()
        defer { releaseAuthLatch.release() }
        let authReturnedBeforeSettle = Mutex(false)
        let probedHosts = Mutex<[String]>([])
        let denialEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    denialFirstStarted.withLock { $0 = true }
                    let entered = await authEnteredGate.waitUntilEntered(timeoutSeconds: 1.0)
                    #expect(entered == true)
                    throw .tailscalePeerDenied("policy denied")
                }
                secondProbeGate.markEntered()
                return 3
            }
        )
        let denialResult = await denialEngine.diagnoseRoute(
            .tailscaleDirect(host: "denied-during-auth.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: {
                if denialFirstStarted.withLock({ $0 }) {
                    authEnteredGate.markEntered()
                    await releaseAuthLatch.waitUntilReleased()
                    authReturnedBeforeSettle.withLock { $0 = true }
                    authCompletedGate.markEntered()
                }
                return true
            },
            timeoutSeconds: 0.6
        )
        #expect(authReturnedBeforeSettle.withLock { $0 } == false)
        if case .authFailed = denialResult.status {
        } else {
            Issue.record("Expected .authFailed while fallback authorization was still held")
        }
        releaseAuthLatch.release()
        let authCompleted = await authCompletedGate.waitUntilEntered(timeoutSeconds: 1.0)
        #expect(authCompleted == true)
        let startedSecond = await secondProbeGate.waitUntilEntered(timeoutSeconds: 0.15)
        #expect(startedSecond == false)
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
    }

    @Test("Slow synchronous cancellation on first probe does not delay cancellation of second probe")
    func slowCancellationOnFirstProbeDoesNotDelaySecondProbeCancellation() async {
        let hostKey = NoisePrivateKey().publicKey
        let secondStarted = Mutex(false)
        let secondCancelledGate = ProbeCheckGate()
        let secondCancelledAt = Mutex<ContinuousClock.Instant?>(nil)
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6", "100.80.12.7"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "100.80.12.5" {
                    await withTaskCancellationHandler {
                        try? await Task.sleep(for: .seconds(5))
                    } onCancel: {
                        Thread.sleep(forTimeInterval: 0.35)
                    }
                    throw .connectionClosed
                }
                if host == "100.80.12.6" {
                    secondStarted.withLock { $0 = true }
                    await withTaskCancellationHandler {
                        try? await Task.sleep(for: .seconds(5))
                    } onCancel: {
                        secondCancelledAt.withLock { $0 = ContinuousClock.now }
                        secondCancelledGate.markEntered()
                    }
                    throw .connectionClosed
                }
                return 3
            }
        )
        let result = await engine.diagnoseRoute(
            .tailscaleDirect(host: "parallel-cancel.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: { !secondStarted.withLock { $0 } },
            timeoutSeconds: 1.0
        )
        let settledAt = ContinuousClock.now
        if case .tierRestricted = result.status {
        } else {
            Issue.record("Expected .tierRestricted when third address entitlement returned false")
        }
        #expect(secondStarted.withLock { $0 } == true)
        let didCancelSecond = await secondCancelledGate.waitUntilEntered(timeoutSeconds: 1.0)
        #expect(didCancelSecond == true)
        let cancelInstant = secondCancelledAt.withLock { $0 }
        #expect(cancelInstant != nil)
        if let cancelInstant {
            let cancelDelay = cancelInstant - settledAt
            #expect(cancelDelay < .milliseconds(150))
        }
    }
}

private final class ProbeCheckGate: Sendable {
    private struct State: Sendable {
        var entered = false
        var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
        var expired: Set<UUID> = []
    }

    private let state = Mutex(State())

    func markEntered() {
        let pending = state.withLock { box -> [CheckedContinuation<Bool, Never>] in
            box.entered = true
            let values = Array(box.waiters.values)
            box.waiters.removeAll()
            box.expired.removeAll()
            return values
        }
        for waiter in pending {
            waiter.resume(returning: true)
        }
    }

    @discardableResult
    func waitUntilEntered(timeoutSeconds: TimeInterval = 1.0) async -> Bool {
        if state.withLock({ $0.entered }) {
            return true
        }
        if Task.isCancelled {
            return false
        }
        let waiterID = UUID()
        let deadline = ContinuousClock.now + .seconds(max(0.01, timeoutSeconds))
        let timerTask = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            self.finishWaiter(id: waiterID)
        }
        defer {
            timerTask.cancel()
            state.withLock { _ = $0.expired.remove(waiterID) }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediateResult = state.withLock { box -> Bool? in
                    if box.entered {
                        return true
                    }
                    if Task.isCancelled || box.expired.remove(waiterID) != nil {
                        return false
                    }
                    box.waiters[waiterID] = continuation
                    return nil
                }
                if let immediateResult {
                    continuation.resume(returning: immediateResult)
                }
            }
        } onCancel: {
            self.finishWaiter(id: waiterID)
        }
    }

    private func finishWaiter(id: UUID) {
        let result = state.withLock { box -> (CheckedContinuation<Bool, Never>, Bool)? in
            if let waiter = box.waiters.removeValue(forKey: id) {
                return (waiter, box.entered)
            }
            if !box.entered {
                box.expired.insert(id)
            }
            return nil
        }
        if let result {
            result.0.resume(returning: result.1)
        }
    }
}

private final class UncancellableReleaseLatch: Sendable {
    private struct State: Sendable {
        var released = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func release() {
        let pending = state.withLock { box -> [CheckedContinuation<Void, Never>] in
            box.released = true
            let values = box.waiters
            box.waiters.removeAll()
            return values
        }
        for waiter in pending {
            waiter.resume()
        }
    }

    func waitUntilReleased() async {
        await withCheckedContinuation { continuation in
            let shouldResume = state.withLock { box -> Bool in
                if box.released {
                    return true
                }
                box.waiters.append(continuation)
                return false
            }
            if shouldResume {
                continuation.resume()
            }
        }
    }
}
