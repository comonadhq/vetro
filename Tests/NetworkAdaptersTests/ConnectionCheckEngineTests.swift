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
            timeoutSeconds: 0.30
        )
        #expect(probeReturned.withLock { $0 } == false)
        let recordedTimeout = try #require(observedProbeTimeout.withLock { $0 })
        #expect(recordedTimeout < 0.27)
        #expect(combinedResult.status == .unreachable(.timedOut))
    }

    @Test("A probe error says if the Mac answered, if another Mac answered, or if nobody did", arguments: [
        (NetworkAdapterError.unauthorizedPeer, RouteDiagnosticStatus.authFailed(.hostRejectedClientKey)),
        (.noise(.authenticationFailed), .authFailed(.hostIdentityMismatch)),
        (.protocolViolation(.unsupportedProtocolVersion(9)), .unreachable(.differentAppVersion)),
        (.hostBusy, .unreachable(.hostBusy)),
        (.peerPersistenceFailed("raw"), .unreachable(.pairedDevicesUnreadable)),
        (.requestTimedOut, .unreachable(.timedOut))
    ])
    func probeErrorSaysWhoAnswered(error: NetworkAdapterError, status: RouteDiagnosticStatus) {
        #expect(ConnectionCheckEngine.status(of: error) == status)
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
            timeoutSeconds: 0.05
        )
        #expect(result.status == .unreachable(.timedOut))
        #expect(cancelFinished.withLock { $0 } == false)
        let enteredCancel = await cancelEnteredGate.waitUntilEntered(timeoutSeconds: 1.5)
        #expect(enteredCancel == true)
        #expect(cancelFinished.withLock { $0 } == false)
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
            timeoutSeconds: 2.0
        )
        #expect(primaryFinished.withLock { $0 } == false)
        #expect(fallbackResult.status == .reachable(latencyMs: 3))
    }
}

@Suite("ConnectionCheckEngine Host Denial and Parallel Cancellation")
struct ConnectionCheckConcurrencyTests {
    @Test("A Host denial on the first address ends the route and never probes the second address")
    func hostDenialEndsTheRouteBeforeTheSecondAddress() async throws {
        let probedHosts = Mutex<[String]>([])
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in ["100.80.12.5", "100.80.12.6"] },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    throw .tailscalePeerDenied("policy denied")
                }
                return 3
            }
        )

        let result = try await engine.diagnoseRoute(
            tailnetRoute("denied-vetro"),
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 2.0
        )

        #expect(result.status == .peerDeniedByHost(detail: "policy denied"))
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
    }

    @Test("Slow synchronous cancellation on first probe does not delay cancellation of second probe")
    func slowCancellationOnFirstProbeDoesNotDelaySecondProbeCancellation() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let secondStartedGate = ProbeCheckGate()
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
                    secondStartedGate.markEntered()
                    await withTaskCancellationHandler {
                        await secondProbeRelease.waitUntilReleased()
                    } onCancel: {
                        secondCancelledGate.markEntered()
                    }
                    throw .connectionClosed
                }
                let didStartSecond = await secondStartedGate.waitUntilEntered(timeoutSeconds: 1.5)
                #expect(didStartSecond == true)
                return 3
            }
        )
        engine.maxStagger = 0.01
        let result = try await engine.diagnoseRoute(
            tailnetRoute("parallel-cancel-vetro"),
            hostPublicKey: hostKey,
            timeoutSeconds: 2.0
        )
        #expect(result.status == .reachable(latencyMs: 3))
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
