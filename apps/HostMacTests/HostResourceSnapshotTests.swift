import CapturePipeline
import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Resource Sampler and Watch Tests")
@MainActor
struct HostResourceSnapshotTests {
    @Test("Fixed memory page sample computes available bytes from free, inactive, speculative, and purgeable pages")
    func fixedMemoryPageSampleAndCPUDeltaCalculation() {
        let sample = HostMemoryPageSample(
            pageSize: 16384,
            totalBytes: 32 * 1_073_741_824,
            activePages: 200_000,
            wiredPages: 100_000,
            compressedPages: 50000,
            freePages: 40000,
            inactivePages: 30000,
            speculativePages: 20000,
            purgeablePages: 10000
        )
        let bytes = HostResourceCalculator.memoryBytes(from: sample)
        #expect(bytes.availableBytes == 100_000 * 16384)
        #expect(bytes.usedBytes == 350_000 * 16384)

        let first = HostCPUTickSample(user: 100, system: 50, idle: 350, nice: 0)
        let second = HostCPUTickSample(user: 160, system: 90, idle: 450, nice: 0)
        #expect(HostResourceCalculator.cpuUsagePermille(previous: nil, current: first) == 300)
        #expect(HostResourceCalculator.cpuUsagePermille(previous: first, current: second) == 500)
    }

    @Test("Mach vm_statistics64 does not double-count speculative pages already included in free_count")
    func machVMStatisticsSubtractsSpeculativeFromFreeCount() {
        var vmStats = vm_statistics64()
        vmStats.active_count = 200_000
        vmStats.wire_count = 100_000
        vmStats.compressor_page_count = 50000
        vmStats.free_count = 60000
        vmStats.inactive_count = 30000
        vmStats.speculative_count = 20000
        vmStats.purgeable_count = 10000

        let sample = SystemHostResourceSampler.makeMemorySample(
            pageSize: 16384,
            totalBytes: 32 * 1_073_741_824,
            vmStats: vmStats
        )
        #expect(sample.freePages == 40000)
        #expect(sample.speculativePages == 20000)
        let bytes = HostResourceCalculator.memoryBytes(from: sample)
        #expect(bytes.availableBytes == 100_000 * 16384)

        var clampedStats = vm_statistics64()
        clampedStats.free_count = 500
        clampedStats.speculative_count = 900
        let clamped = SystemHostResourceSampler.makeMemorySample(
            pageSize: 16384,
            totalBytes: 1_073_741_824,
            vmStats: clampedStats
        )
        #expect(clamped.freePages == 0)
    }

    @Test("View-only watch sends desktop snapshots every 2 s [control:host-resource-sampler-watch]")
    func viewOnlyWatchTestClockUnwatchAndSessionEnd() async throws {
        let desktopFirst = try HostResourceSnapshot(
            cpuUsagePermille: 220,
            memoryUsedBytes: 10_000_000_000,
            memoryAvailableBytes: 22_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 400_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 1000,
            battery: nil
        )
        let desktopSecond = try HostResourceSnapshot(
            cpuUsagePermille: 610,
            memoryUsedBytes: 14_000_000_000,
            memoryAvailableBytes: 18_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 399_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 1002,
            battery: nil
        )
        let sampler = SequenceHostResourceSampler(snapshots: [desktopFirst, desktopSecond])
        let testClock = ManualResourceClock()
        let controller = try makeController(sampler: sampler, clock: testClock, accessibilityTrusted: false)
        let client = try await startPairedSession(on: controller)
        #expect(controller.isForcedViewOnly)

        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setResourceWatch(enabled: true).encode()
        ))
        let firstReceived = try await receiveResourceSnapshot(on: client)
        #expect(firstReceived == desktopFirst)
        #expect(firstReceived.battery == nil)

        try await waitUntilMain { testClock.pendingSleepCount() == 1 }
        testClock.advance(by: .seconds(2))

        let secondReceived = try await receiveResourceSnapshot(on: client)
        #expect(secondReceived == desktopSecond)
        #expect(secondReceived.battery == nil)

        try await waitUntilMain { testClock.pendingSleepCount() == 1 }
        let sampleCountBeforeUnwatch = sampler.sampleCount()
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setResourceWatch(enabled: false).encode()
        ))
        try await waitUntilMain { controller.power.resourceWatchTask == nil }
        testClock.advance(by: .seconds(10))
        try await Task.sleep(for: .milliseconds(20))
        #expect(sampler.sampleCount() == sampleCountBeforeUnwatch)

        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setResourceWatch(enabled: true).encode()
        ))
        try await waitUntilMain { testClock.pendingSleepCount() == 1 }
        let countBeforeDisconnect = sampler.sampleCount()
        await client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        testClock.advance(by: .seconds(10))
        try await Task.sleep(for: .milliseconds(20))
        #expect(sampler.sampleCount() == countBeforeDisconnect)

        await controller.stopHosting()
    }

    @Test("Pre-handshake watch sends 0 snapshots and laptop snapshot includes battery")
    func preHandshakeSendsZeroAndLaptopIncludesBattery() async throws {
        let laptopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 150,
            memoryUsedBytes: 6_000_000_000,
            memoryAvailableBytes: 10_000_000_000,
            memoryTotalBytes: 16_000_000_000,
            diskAvailableBytes: 200_000_000_000,
            diskTotalBytes: 512_000_000_000,
            uptimeSeconds: 3600,
            battery: HostBatteryState(percent: 84, isCharging: true)
        )
        let sampler = SequenceHostResourceSampler(snapshots: [laptopSnapshot])
        let testClock = ManualResourceClock()
        let controller = try makeController(sampler: sampler, clock: testClock, accessibilityTrusted: true)
        try await controller.startHosting(port: 0)
        let arbiter = try #require(controller.sessionArbiter)

        await controller.handleSetResourceWatch(enabled: true, sessionID: UUID(), on: arbiter)
        #expect(sampler.sampleCount() == 0)

        let client = try await pairAndNegotiate(on: controller)
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.setResourceWatch(enabled: true).encode()
        ))
        let received = try await receiveResourceSnapshot(on: client)
        #expect(received.battery == laptopSnapshot.battery)

        await client.close()
        await controller.stopHosting()
    }

    private func makeController(
        sampler: SequenceHostResourceSampler,
        clock: ManualResourceClock,
        accessibilityTrusted: Bool
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: accessibilityTrusted),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(
                resourceSampler: sampler,
                resourceWatchInterval: .seconds(2),
                resourceClock: clock
            )
        )
    }

    private func startPairedSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
        try await controller.startHosting(port: 0)
        return try await pairAndNegotiate(on: controller)
    }

    private func pairAndNegotiate(on controller: HostSessionController) async throws -> ClientQuicTransport {
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    private func receiveResourceSnapshot(on client: ClientQuicTransport) async throws -> HostResourceSnapshot {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload)
            else {
                continue
            }
            if case let .resourceSnapshot(snapshot) = message {
                return snapshot
            }
        }
        Issue.record("Timed out waiting for resourceSnapshot")
        return try HostResourceSnapshot(
            cpuUsagePermille: 0,
            memoryUsedBytes: 0,
            memoryAvailableBytes: 0,
            memoryTotalBytes: 1,
            diskAvailableBytes: 0,
            diskTotalBytes: 1,
            uptimeSeconds: 0,
            battery: nil
        )
    }
}

final class SequenceHostResourceSampler: HostResourceSampling {
    private struct State {
        let snapshots: [HostResourceSnapshot]
        var index = 0
        var calls = 0
    }

    private let state: Mutex<State>

    init(snapshots: [HostResourceSnapshot]) {
        state = Mutex(State(snapshots: snapshots))
    }

    func sampleSnapshot() -> HostResourceSnapshot? {
        state.withLock { current in
            current.calls += 1
            guard !current.snapshots.isEmpty else {
                return nil
            }
            let item = current.snapshots[min(current.index, current.snapshots.count - 1)]
            current.index += 1
            return item
        }
    }

    func sampleCount() -> Int {
        state.withLock(\.calls)
    }
}

final class ManualResourceClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Self {
            Self(offset: offset + duration)
        }

        func duration(to other: Self) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Waiter {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var waiters: [Waiter] = []
    }

    private let state = Mutex<State>(State())

    var now: Instant {
        state.withLock(\.now)
    }

    var minimumResolution: Duration {
        .milliseconds(1)
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        if deadline <= now {
            try Task.checkCancellation()
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldResumeImmediately = state.withLock { current -> Bool in
                    if deadline <= current.now {
                        return true
                    }
                    current.waiters.append(Waiter(id: waiterID, deadline: deadline, continuation: continuation))
                    return false
                }
                if shouldResumeImmediately {
                    continuation.resume()
                }
            }
        } onCancel: {
            let cancelled = state.withLock { current -> CheckedContinuation<Void, any Error>? in
                guard let idx = current.waiters.firstIndex(where: { $0.id == waiterID }) else {
                    return nil
                }
                return current.waiters.remove(at: idx).continuation
            }
            cancelled?.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let ready = state.withLock { current -> [CheckedContinuation<Void, any Error>] in
            current.now = current.now.advanced(by: duration)
            var due: [CheckedContinuation<Void, any Error>] = []
            current.waiters.removeAll { waiter in
                if waiter.deadline <= current.now {
                    due.append(waiter.continuation)
                    return true
                }
                return false
            }
            return due
        }
        for continuation in ready {
            continuation.resume()
        }
    }

    func pendingSleepCount() -> Int {
        state.withLock(\.waiters.count)
    }
}
