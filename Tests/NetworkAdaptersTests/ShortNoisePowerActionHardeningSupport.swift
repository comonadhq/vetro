import CryptoKit
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

let isolatedSlowRefreshPolling = TailnetStatusPolling(interval: .seconds(3600), maxBackoff: .seconds(3600))

func makeWaitClock(
    clock: ManualTestClock,
    origin: ContinuousClock.Instant
) -> WaitClock {
    WaitClock(
        now: { origin + clock.now.offset },
        sleepUntil: { deadline in
            try await clock.sleep(until: ManualTestClock.Instant(offset: deadline - origin), tolerance: nil)
        }
    )
}

extension HostSessionArbiter {
    func wait(on clock: WaitClock) {
        waitClock = clock
    }
}

func makeSlowRefreshTailnet(
    initial: TailnetNodeStatus,
    delayed: TailnetNodeStatus,
    clock: ManualTestClock,
    origin: ContinuousClock.Instant
) -> (driver: SlowRefreshTailnetDriver, tailnet: ClientTailnet) {
    let driver = SlowRefreshTailnetDriver(initialStatus: initial, delayedStatus: delayed)
    let tailnet = ClientTailnet(
        driver: driver,
        configuration: TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            stateDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent("tailnet-slow-\(UUID().uuidString)"),
            stateKey: SymmetricKey(size: .bits256)
        ),
        polling: isolatedSlowRefreshPolling,
        waitClock: makeWaitClock(clock: clock, origin: origin)
    )
    return (driver, tailnet)
}

func withSlowRefreshCase(
    initial: TailnetNodeStatus,
    delayed: TailnetNodeStatus,
    wait: @escaping @Sendable (ClientTailnet, ContinuousClock.Instant) async -> Bool,
    body: (ManualTestClock, SlowRefreshTailnetDriver, Task<Bool, Never>) async throws -> Void
) async throws {
    let clock = ManualTestClock()
    let origin = ContinuousClock.now
    let pair = makeSlowRefreshTailnet(initial: initial, delayed: delayed, clock: clock, origin: origin)
    try await pair.tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
    let waitTask = Task {
        await wait(pair.tailnet, origin)
    }
    let outcome: Result<Void, any Error>
    do {
        try await withTaskCancellationHandler {
            try await pair.driver.entered.waitUntilSignaled()
            try await clock.waitUntilPendingSleepCount(atLeast: 1)
            try await body(clock, pair.driver, waitTask)
            pair.driver.releaseGate.release()
            try await pair.driver.completed.waitUntilSignaled()
        } onCancel: {
            waitTask.cancel()
            pair.driver.releaseGate.release()
            clock.advance(by: .seconds(60))
        }
        outcome = .success(())
    } catch {
        outcome = .failure(error)
    }
    waitTask.cancel()
    pair.driver.releaseGate.release()
    clock.advance(by: .seconds(60))
    _ = await waitTask.value
    if pair.driver.entered.isReleased {
        await pair.driver.completed.waitUntilReleased()
    }
    do {
        try await pair.tailnet.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)
    } catch {
        if case .success = outcome {
            throw error
        }
    }
    try outcome.get()
}

func expectExpiredDeadlineSkipsRefresh(
    initial: TailnetNodeStatus,
    delayed: TailnetNodeStatus
) async throws {
    let clock = ManualTestClock()
    let origin = ContinuousClock.now
    let pair = makeSlowRefreshTailnet(initial: initial, delayed: delayed, clock: clock, origin: origin)
    try await pair.tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
    let ready = await pair.tailnet.waitUntilRunning(until: origin)
    try await pair.tailnet.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)
    #expect(ready == false)
    #expect(!pair.driver.entered.isReleased)
    #expect(clock.pendingSleepCount == 0)
}

func makeRunningTailnetStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            account: TailnetAccount(
                loginName: "alex@example.com",
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b3.ts.net"
            ),
            addresses: ["100.80.12.20"],
            keyExpiry: nil
        ),
        homeRelayRegion: "lhr",
        peers: []
    )
}

final class FallbackAttemptRecorder: Sendable {
    private struct State {
        var attempted: [String] = []
        var errorDetail: String?
    }

    private let state = Mutex(State())

    var attempted: [String] { state.withLock { $0.attempted } }
    var errorDetail: String? { state.withLock { $0.errorDetail } }
    func recordAttempt(_ value: String) { state.withLock { $0.attempted.append(value) } }
    func recordErrorDetail(_ value: String) { state.withLock { $0.errorDetail = value } }
}

final class PowerReplyHoldLatch: Sendable {
    private struct State {
        var released = false
        var waiters: [CheckedContinuation<Void, Never>] = []
        var cancellableWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    }

    private let state = Mutex(State())

    var isReleased: Bool { state.withLock { $0.released } }

    func waitUntilReleased() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let shouldResume = state.withLock { current -> Bool in
                if current.released { return true }
                current.waiters.append(continuation)
                return false
            }
            if shouldResume {
                continuation.resume()
            }
        }
    }

    func waitUntilSignaled() async throws {
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome = state.withLock { current -> Bool? in
                    if current.released { return true }
                    if Task.isCancelled { return false }
                    current.cancellableWaiters[waiterID] = continuation
                    return nil
                }
                if outcome == true {
                    continuation.resume()
                } else if outcome == false {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let cancelled = state.withLock { current in
                current.cancellableWaiters.removeValue(forKey: waiterID)
            }
            cancelled?.resume(throwing: CancellationError())
        }
    }

    func release() {
        let pending = state.withLock { current in
            current.released = true
            let waiters = current.waiters
            let cancellable = Array(current.cancellableWaiters.values)
            current.waiters.removeAll()
            current.cancellableWaiters.removeAll()
            return (waiters, cancellable)
        }
        for waiter in pending.0 {
            waiter.resume()
        }
        for waiter in pending.1 {
            waiter.resume()
        }
    }
}

actor SlowRefreshTailnetDriver: TailnetNodeDriver {
    nonisolated let entered = PowerReplyHoldLatch()
    nonisolated let releaseGate = PowerReplyHoldLatch()
    nonisolated let completed = PowerReplyHoldLatch()

    private let initialStatus: TailnetNodeStatus
    private let delayedStatus: TailnetNodeStatus
    private var statusReadCount = 0
    private var running = false

    init(initialStatus: TailnetNodeStatus, delayedStatus: TailnetNodeStatus) {
        self.initialStatus = initialStatus
        self.delayedStatus = delayedStatus
    }

    func start(_: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        running = true
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard running else {
            throw .notStarted
        }
        statusReadCount += 1
        if statusReadCount == 1 {
            return initialStatus
        }
        entered.release()
        await releaseGate.waitUntilReleased()
        completed.release()
        return delayedStatus
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {}
    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("Client serves no whois")
    }

    func ping(_: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        .reply(latency: .milliseconds(5))
    }

    func logout() async throws(TailnetDriverError) {}
    func stop() async { running = false }
    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("Client runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? { nil }
    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}
    func openPacketPath(to _: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 { 50001 }
    func closePacketPath(port _: UInt16) async {}
    func closeRelays() async {}
}
