import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("ConnectionCheckEngine Deadlines, Entitlement, and Staggered Probes")
struct ConnectionCheckEngineTests {
    @Test("ConnectionCheckEngine bounds stalled DNS resolution to route timeout and honors cancellation")
    func stalledDNSResolutionRespectsRouteTimeout() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let dnsLatch = UncancellableReleaseLatch()
        defer { dnsLatch.release() }
        let dnsReturned = Mutex(false)
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await dnsLatch.waitUntilReleased()
                dnsReturned.withLock { $0 = true }
                return ["192.168.1.20"]
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in 5 }
        )
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "stalled.local", port: 54321),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.05
        )
        #expect(dnsReturned.withLock { $0 } == false)
        #expect(result.status == .unreachable(.timedOut))

        let probeLatch = UncancellableReleaseLatch()
        defer { probeLatch.release() }
        let probeReturned = Mutex(false)
        let observedProbeTimeout = Mutex<TimeInterval?>(nil)
        let combinedEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                try? await Task.sleep(for: .milliseconds(60))
                return ["192.168.1.20"]
            },
            probeQUIC: { _, _, _, timeoutSeconds throws(NetworkAdapterError) in
                observedProbeTimeout.withLock { $0 = timeoutSeconds }
                await probeLatch.waitUntilReleased()
                probeReturned.withLock { $0 = true }
                return 5
            }
        )
        let combinedResult = await combinedEngine.diagnoseRoute(
            .localNetwork(host: "slow-then-stall.local", port: 54321),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.30
        )
        #expect(probeReturned.withLock { $0 } == false)
        let recordedTimeout = try #require(observedProbeTimeout.withLock { $0 })
        #expect(recordedTimeout < 0.27)
        #expect(combinedResult.status == .unreachable(.timedOut))
    }

    @Test("ConnectionCheckEngine resumes caller at deadline before slow synchronous cancellation handler finishes")
    func deadlineReturnsBeforeSlowSynchronousCancellationHandler() async {
        let hostKey = NoisePrivateKey().publicKey
        let operationRelease = UncancellableReleaseLatch()
        let cancelRelease = DispatchSemaphore(value: 0)
        defer {
            cancelRelease.signal()
            operationRelease.release()
        }
        let cancelEnteredGate = ProbeCheckGate()
        let cancelFinished = Mutex(false)
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await withTaskCancellationHandler {
                    await operationRelease.waitUntilReleased()
                    return ["192.168.1.20"]
                } onCancel: {
                    cancelEnteredGate.markEntered()
                    _ = cancelRelease.wait(timeout: .now() + 2.0)
                    cancelFinished.withLock { $0 = true }
                }
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in 5 }
        )
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "slow-cancel.local", port: 54321),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.05
        )
        #expect(result.status == .unreachable(.timedOut))
        #expect(cancelFinished.withLock { $0 } == false)
        let enteredCancel = await cancelEnteredGate.waitUntilEntered(timeoutSeconds: 1.5)
        #expect(enteredCancel == true)
        #expect(cancelFinished.withLock { $0 } == false)
    }

    @Test("ConnectionCheckEngine rechecks Personal entitlement before each Tailscale address probe")
    func rechecksPersonalEntitlementBeforeEachTailscaleAddressProbe() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let hasPersonal = Mutex(true)
        let probedHosts = Mutex<[String]>([])
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "dual-vetro.tail1a2b3.ts.net" ? ["100.80.12.5", "100.80.12.6"] : []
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
        let result = try await engine.diagnoseRoute(
            tailnetRoute("dual-vetro"),
            hostPublicKey: hostKey,
            hostAllowance: { hasPersonal.withLock { $0 } ? .personal : .free(.extra) },
            timeoutSeconds: 2.0
        )
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
        #expect(result.status == ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost))
    }

    @Test("On Free, Connection Check probes the tailnet route of the included Host only, and no Cloudflare route")
    func freeProbesOnlyTheIncludedHostTailnetRoute() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let quicProbes = Mutex<[String]>([])
        let tunnelProbes = Mutex<[TransportRoute]>([])
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                quicProbes.withLock { $0.append(host) }
                return 4
            },
            probeDualWSS: { route, _, _, _ throws(NetworkAdapterError) in
                tunnelProbes.withLock { $0.append(route) }
                return 9
            }
        )
        let routes = try [tailnetRoute("studio-vetro"), .cloudflareNamedTunnel(hostname: "mac.example.com")]

        let included = await engine.diagnoseRoutes(routes, hostPublicKey: hostKey, hostAllowance: .free(.included))
        let extra = await engine.diagnoseRoutes(routes, hostPublicKey: hostKey, hostAllowance: .free(.extra))

        let tunnelDenied = ConnectionCheckEngine.tierRestrictedStatus(for: .cloudflareTunnel)
        #expect(included.map(\.status) == [.reachable(latencyMs: 4), tunnelDenied])
        #expect(extra.map(\.status) == [ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost), tunnelDenied])
        #expect(quicProbes.withLock { $0 } == ["100.80.12.5"])
        #expect(tunnelProbes.withLock { $0 }.isEmpty)
    }

    @Test(
        "ConnectionCheckEngine staggers multi-address probes under shared deadline without cancelling slow first probe"
    )
    func staggeredProbesAllowSlowFirstAddressToSucceedWithinSharedDeadline() async {
        let hostKey = NoisePrivateKey().publicKey
        let secondaryFailedGate = ProbeCheckGate()
        var slowPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "slow-primary.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    let sawSecondaryFail = await secondaryFailedGate.waitUntilEntered(timeoutSeconds: 1.5)
                    #expect(sawSecondaryFail == true)
                    guard !Task.isCancelled else {
                        throw .connectionClosed
                    }
                    return 7
                }
                secondaryFailedGate.markEntered()
                throw .connectionFailed("secondary down")
            }
        )
        slowPrimaryEngine.maxStagger = 0.01
        let slowPrimaryResult = await slowPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "slow-primary.local", port: 54321),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 2.0
        )
        #expect(slowPrimaryResult.status == .reachable(latencyMs: 7))

        let blackholeLatch = UncancellableReleaseLatch()
        defer { blackholeLatch.release() }
        let primaryFinished = Mutex(false)
        var blackholedPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "blackhole.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    await blackholeLatch.waitUntilReleased()
                    primaryFinished.withLock { $0 = true }
                    return 99
                }
                return 3
            }
        )
        blackholedPrimaryEngine.maxStagger = 0.01
        let fallbackResult = await blackholedPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "blackhole.local", port: 54321),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 2.0
        )
        #expect(primaryFinished.withLock { $0 } == false)
        #expect(fallbackResult.status == .reachable(latencyMs: 3))
    }
}

@Suite("ConnectionCheckEngine Entitlement and Parallel Cancellation")
struct ConnectionCheckConcurrencyTests {
    @Test("Pending fallback entitlement check does not block first probe success")
    func pendingFallbackEntitlementDoesNotBlockFirstProbeSuccess() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let successFirstStarted = Mutex(false)
        let fallbackAuthEnteredGate = ProbeCheckGate()
        let authReleaseLatch = UncancellableReleaseLatch()
        defer { authReleaseLatch.release() }
        let authReturnedBeforeSuccess = Mutex(false)
        var successEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "100.80.12.5" {
                    successFirstStarted.withLock { $0 = true }
                    let entered = await fallbackAuthEnteredGate.waitUntilEntered(timeoutSeconds: 1.5)
                    #expect(entered == true)
                    return 6
                }
                throw .connectionFailed("down")
            }
        )
        successEngine.maxStagger = 0.01
        let successResult = try await successEngine.diagnoseRoute(
            tailnetRoute("slow-auth-vetro"),
            hostPublicKey: hostKey,
            hostAllowance: {
                if successFirstStarted.withLock({ $0 }) {
                    fallbackAuthEnteredGate.markEntered()
                    await authReleaseLatch.waitUntilReleased()
                    authReturnedBeforeSuccess.withLock { $0 = true }
                }
                return .personal
            },
            timeoutSeconds: 2.0
        )
        #expect(authReturnedBeforeSuccess.withLock { $0 } == false)
        #expect(successResult.status == .reachable(latencyMs: 6))
    }

    @Test("Host denial settles while fallback entitlement is held and never starts second probe")
    func hostDenialSettlesWhileFallbackEntitlementIsPending() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let denialFirstStarted = Mutex(false)
        let authEnteredGate = ProbeCheckGate()
        let authCompletedGate = ProbeCheckGate()
        let secondProbeGate = ProbeCheckGate()
        let releaseAuthLatch = UncancellableReleaseLatch()
        defer { releaseAuthLatch.release() }
        let authReturnedBeforeSettle = Mutex(false)
        let probedHosts = Mutex<[String]>([])
        var denialEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    denialFirstStarted.withLock { $0 = true }
                    let entered = await authEnteredGate.waitUntilEntered(timeoutSeconds: 1.5)
                    #expect(entered == true)
                    throw .tailscalePeerDenied("policy denied")
                }
                secondProbeGate.markEntered()
                return 3
            }
        )
        denialEngine.maxStagger = 0.01
        let denialResult = try await denialEngine.diagnoseRoute(
            tailnetRoute("denied-vetro"),
            hostPublicKey: hostKey,
            hostAllowance: {
                if denialFirstStarted.withLock({ $0 }) {
                    authEnteredGate.markEntered()
                    await releaseAuthLatch.waitUntilReleased()
                    authReturnedBeforeSettle.withLock { $0 = true }
                    authCompletedGate.markEntered()
                }
                return .personal
            },
            timeoutSeconds: 2.0
        )
        #expect(authReturnedBeforeSettle.withLock { $0 } == false)
        if case .peerDeniedByHost = denialResult.status {
        } else {
            Issue.record("Expected .peerDeniedByHost while fallback authorization was still held")
        }
        releaseAuthLatch.release()
        let authCompleted = await authCompletedGate.waitUntilEntered(timeoutSeconds: 1.5)
        #expect(authCompleted == true)
        let startedSecond = await secondProbeGate.waitUntilEntered(timeoutSeconds: 0.03)
        #expect(startedSecond == false)
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
    }

    @Test("Slow synchronous cancellation on first probe does not delay cancellation of second probe")
    func slowCancellationOnFirstProbeDoesNotDelaySecondProbeCancellation() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let secondStarted = Mutex(false)
        let firstProbeRelease = UncancellableReleaseLatch()
        let secondProbeRelease = UncancellableReleaseLatch()
        let firstCancelRelease = DispatchSemaphore(value: 0)
        defer {
            firstCancelRelease.signal()
            firstProbeRelease.release()
            secondProbeRelease.release()
        }
        let firstCancelFinished = Mutex(false)
        let secondCancelledGate = ProbeCheckGate()
        var engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6", "100.80.12.7"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "100.80.12.5" {
                    await withTaskCancellationHandler {
                        await firstProbeRelease.waitUntilReleased()
                    } onCancel: {
                        _ = firstCancelRelease.wait(timeout: .now() + 2.0)
                        firstCancelFinished.withLock { $0 = true }
                    }
                    throw .connectionClosed
                }
                if host == "100.80.12.6" {
                    secondStarted.withLock { $0 = true }
                    await withTaskCancellationHandler {
                        await secondProbeRelease.waitUntilReleased()
                    } onCancel: {
                        secondCancelledGate.markEntered()
                    }
                    throw .connectionClosed
                }
                return 3
            }
        )
        engine.maxStagger = 0.01
        let result = try await engine.diagnoseRoute(
            tailnetRoute("parallel-cancel-vetro"),
            hostPublicKey: hostKey,
            hostAllowance: { secondStarted.withLock { $0 } ? .free(.extra) : .personal },
            timeoutSeconds: 2.0
        )
        #expect(result.status == ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost))
        #expect(secondStarted.withLock { $0 } == true)
        let didCancelSecond = await secondCancelledGate.waitUntilEntered(timeoutSeconds: 1.5)
        #expect(didCancelSecond == true)
        #expect(firstCancelFinished.withLock { $0 } == false)
    }
}

private func tailnetRoute(_ node: String) throws -> TransportRoute {
    try .tailnet(TailnetRoute.parse("ts://\(node).tail1a2b3.ts.net"))
}

private final class ProbeGateWaiterBox: Sendable {
    private struct Slot: Sendable {
        var settled = false
        var result: Bool?
        var continuation: CheckedContinuation<Bool, Never>?
    }

    private let slot = Mutex(Slot())

    func settle(_ value: Bool) {
        let continuation = slot.withLock { current -> CheckedContinuation<Bool, Never>? in
            guard !current.settled else {
                return nil
            }
            current.settled = true
            current.result = value
            let saved = current.continuation
            current.continuation = nil
            return saved
        }
        continuation?.resume(returning: value)
    }

    func register(_ continuation: CheckedContinuation<Bool, Never>) {
        let earlyResult = slot.withLock { current -> Bool? in
            if current.settled {
                return current.result ?? false
            }
            current.continuation = continuation
            return nil
        }
        if let earlyResult {
            continuation.resume(returning: earlyResult)
        }
    }
}

private final class ProbeCheckGate: Sendable {
    private struct State: Sendable {
        var entered = false
        var waiters: [UUID: ProbeGateWaiterBox] = [:]
    }

    private let state = Mutex(State())

    func markEntered() {
        let pending = state.withLock { box -> [ProbeGateWaiterBox] in
            box.entered = true
            let values = Array(box.waiters.values)
            box.waiters.removeAll()
            return values
        }
        for waiter in pending {
            waiter.settle(true)
        }
    }

    @discardableResult
    func waitUntilEntered(timeoutSeconds: TimeInterval = 1.0) async -> Bool {
        let waiterID = UUID()
        let waiterBox = ProbeGateWaiterBox()
        let alreadyEntered = state.withLock { box -> Bool in
            if box.entered {
                return true
            }
            box.waiters[waiterID] = waiterBox
            return false
        }
        if alreadyEntered {
            return true
        }
        let deadline = ContinuousClock.now + .seconds(max(0.01, timeoutSeconds))
        let timerTask = Task {
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
                self.expire(id: waiterID, box: waiterBox)
            } catch {}
        }
        defer {
            timerTask.cancel()
            state.withLock { _ = $0.waiters.removeValue(forKey: waiterID) }
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    self.expire(id: waiterID, box: waiterBox)
                }
                waiterBox.register(continuation)
            }
        } onCancel: {
            self.expire(id: waiterID, box: waiterBox)
        }
    }

    private func expire(id: UUID, box: ProbeGateWaiterBox) {
        state.withLock { _ = $0.waiters.removeValue(forKey: id) }
        box.settle(false)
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

    func waitUntilReleased(maxWaitSeconds: TimeInterval = 3.0) async {
        let deadline = ContinuousClock.now + .seconds(max(0.05, maxWaitSeconds))
        let safetyTimer = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            if !Task.isCancelled { self.release() }
        }
        defer { safetyTimer.cancel() }
        await withCheckedContinuation { continuation in
            let shouldResume = state.withLock { box -> Bool in
                if box.released { return true }
                box.waiters.append(continuation)
                return false
            }
            if shouldResume { continuation.resume() }
        }
    }
}
