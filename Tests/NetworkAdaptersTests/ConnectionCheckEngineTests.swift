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

    @Test("Pending fallback entitlement check does not block first probe success or start second probe after denial")
    func pendingFallbackEntitlementDoesNotBlockResultsOrStartFallbackAfterDenial() async {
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

        let denialFirstStarted = Mutex(false)
        let denialGate = ProbeCheckGate()
        let probedHosts = Mutex<[String]>([])
        let denialEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    denialFirstStarted.withLock { $0 = true }
                    await denialGate.waitUntilEntered()
                    throw .tailscalePeerDenied("policy denied")
                }
                return 3
            }
        )
        let denialResult = await denialEngine.diagnoseRoute(
            .tailscaleDirect(host: "denied-during-auth.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: {
                if denialFirstStarted.withLock({ $0 }) {
                    await denialGate.markEntered()
                    try? await Task.sleep(for: .milliseconds(80))
                }
                return true
            },
            timeoutSeconds: 1.5
        )
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
        if case .authFailed = denialResult.status {
        } else {
            Issue.record("Expected .authFailed without starting second probe")
        }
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
                        Task { await secondCancelledGate.markEntered() }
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
        await secondCancelledGate.waitUntilEntered()
        let cancelInstant = secondCancelledAt.withLock { $0 }
        #expect(cancelInstant != nil)
        if let cancelInstant {
            let cancelDelay = cancelInstant - settledAt
            #expect(cancelDelay < .milliseconds(150))
        }
    }
}

private actor ProbeCheckGate {
    private var entered = false
    private var waiter: CheckedContinuation<Void, Never>?

    func markEntered() {
        entered = true
        waiter?.resume()
        waiter = nil
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { waiter = $0 }
        }
    }
}
