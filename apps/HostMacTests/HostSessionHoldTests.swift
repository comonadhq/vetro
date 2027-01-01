import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Session Keep-Awake Hold Tests")
@MainActor
struct HostSessionHoldTests {
    @Test("Active Session holds system and display across view-only [control:host-session-hold-lifecycle]")
    func sessionHoldPersistsInViewOnlyAndPreemptsOldSession() async throws {
        let port = RecordingPowerAssertionPort()
        let controller = try makeController(assertionPort: port, accessibilityTrusted: true)
        try await controller.startHosting(port: 0)
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        #expect(port.activeAssertions().isEmpty)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let clientKey = NoisePrivateKey()
        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await firstClient.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPad"
        )
        try await waitUntilMain { controller.activeSessionID != nil }
        #expect(port.activeAssertions().isEmpty)

        try await sendHelloAndAwaitWelcome(on: firstClient, deviceName: "Alex iPad", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        let firstSessionID = try #require(controller.activeSessionID)
        #expect(port.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        await controller.setViewOnly(true)
        #expect(controller.isViewOnly)
        #expect(port.activeKinds() == [.systemIdleSleep, .displayIdleSleep])
        await controller.setViewOnly(false)

        let secondClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await secondClient.connect(host: "127.0.0.1", port: listeningPort, hostPublicKey: hostPublicKey)
        try await waitUntilMain {
            controller.activeSessionID != nil && controller.activeSessionID != firstSessionID
        }
        #expect(controller.sessionHold.hasHold(for: firstSessionID) == false)
        #expect(port.activeAssertions().isEmpty)

        try await sendHelloAndAwaitWelcome(on: secondClient, deviceName: "Alex iPad", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        let secondSessionID = try #require(controller.activeSessionID)
        #expect(controller.sessionHold.hasHold(for: firstSessionID) == false)
        #expect(controller.sessionHold.hasSystemHold(for: secondSessionID))
        #expect(controller.sessionHold.hasDisplayHold(for: secondSessionID))
        #expect(controller.sessionHold.activeSessionCount == 1)

        await firstClient.close()
        await secondClient.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(controller.sessionHold.activeAssertionCount == 0)
        #expect(port.activeAssertions().isEmpty)
        await controller.stopHosting()
    }

    @Test("Hold releases on Stop Hosting and revoke, forced view-only keeps hold, and lock releases display")
    func stopHostingForcedViewOnlyLockAndRevoke() async throws {
        let port = RecordingPowerAssertionPort()
        let controller = try makeController(assertionPort: port, accessibilityTrusted: false)
        try await controller.startHosting(port: 0)
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let clientKey = NoisePrivateKey()
        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await firstClient.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await sendHelloAndAwaitWelcome(on: firstClient, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        let sessionID = try #require(controller.activeSessionID)
        #expect(controller.isForcedViewOnly)
        #expect(port.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        controller.releaseSessionDisplayHold(for: sessionID)
        #expect(controller.sessionHold.hasSystemHold(for: sessionID))
        #expect(controller.sessionHold.hasDisplayHold(for: sessionID) == false)
        #expect(port.activeKinds() == [.systemIdleSleep])

        await controller.stopHosting()
        #expect(controller.sessionHold.activeAssertionCount == 0)
        #expect(port.activeAssertions().isEmpty)
        await firstClient.close()

        try await controller.startHosting(port: 0)
        let restartedPort = try #require(controller.listeningPort)
        let secondClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await secondClient.connect(host: "127.0.0.1", port: restartedPort, hostPublicKey: hostPublicKey)
        try await sendHelloAndAwaitWelcome(on: secondClient, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        #expect(port.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        let peer = try #require(controller.pairedPeers.first)
        try await controller.revokePeer(peer)
        #expect(controller.sessionHold.activeAssertionCount == 0)
        #expect(port.activeAssertions().isEmpty)

        await secondClient.close()
        await controller.stopHosting()
    }

    @Test("A release during the start of a hold sees the full hold or none [control:hold-one-step]")
    func releaseDuringTheStartSeesTheFullHold() async throws {
        let sessionID = UUID()
        let port = InterruptedAssertionPort()
        let hold = HostSessionHold(port: port)
        let released = Mutex<Task<[UUID: HostReleasedHold], Never>?>(nil)
        port.runDuringFirstCreation {
            let finished = DispatchSemaphore(value: 0)
            released.withLock {
                $0 = Task.detached {
                    defer { finished.signal() }
                    return hold.releaseAllSessions()
                }
            }
            _ = finished.wait(timeout: .now() + 0.05)
        }

        hold.acquire(for: sessionID)

        let release = try #require(released.withLock { $0 })
        #expect(await release.value == [sessionID: HostReleasedHold(system: true, display: true)])
        #expect(port.activeKinds().isEmpty)
        #expect(hold.activeAssertionCount == 0)
    }

    @Test("Unauthenticated pre-handshake peer acquires zero power assertions")
    func preHandshakePeerTakesZeroAssertions() async throws {
        let port = RecordingPowerAssertionPort()
        let controller = try makeController(assertionPort: port, accessibilityTrusted: true)
        try await controller.startHosting(port: 0)

        controller.acquireSessionHold(for: UUID())
        #expect(controller.sessionHold.activeAssertionCount == 0)
        #expect(port.activeAssertions().isEmpty)

        await controller.stopHosting()
    }

    private func makeController(
        assertionPort: RecordingPowerAssertionPort,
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
            powerServices: HostPowerServices(assertionPort: assertionPort)
        )
    }
}

private final class InterruptedAssertionPort: PowerAssertionPort {
    private let recorder = RecordingPowerAssertionPort()
    private let interruption = Mutex<(@Sendable () -> Void)?>(nil)

    func runDuringFirstCreation(_ interruption: @escaping @Sendable () -> Void) {
        self.interruption.withLock { $0 = interruption }
    }

    func createAssertion(kind: HostPowerAssertionKind, name: String) -> UInt32? {
        let interrupt = interruption.withLock { current in
            defer { current = nil }
            return current
        }
        interrupt?()
        return recorder.createAssertion(kind: kind, name: name)
    }

    func releaseAssertion(id: UInt32) {
        recorder.releaseAssertion(id: id)
    }

    func activeKinds() -> Set<HostPowerAssertionKind> {
        recorder.activeKinds()
    }
}

final class RecordingPowerAssertionPort: PowerAssertionPort {
    private struct State {
        var nextID: UInt32 = 1
        var active: [UInt32: HostPowerAssertionKind] = [:]
        var createdKinds: [HostPowerAssertionKind] = []
        var releasedIDs: [UInt32] = []
        var onRelease: (@Sendable () -> Void)?
    }

    private let state = Mutex<State>(State())

    func setOnRelease(_ callback: (@Sendable () -> Void)?) {
        state.withLock { $0.onRelease = callback }
    }

    func createAssertion(kind: HostPowerAssertionKind, name _: String) -> UInt32? {
        state.withLock { current in
            let id = current.nextID
            current.nextID &+= 1
            current.active[id] = kind
            current.createdKinds.append(kind)
            return id
        }
    }

    func releaseAssertion(id: UInt32) {
        let callback = state.withLock { current -> (@Sendable () -> Void)? in
            current.active.removeValue(forKey: id)
            current.releasedIDs.append(id)
            return current.onRelease
        }
        callback?()
    }

    func activeAssertions() -> [UInt32: HostPowerAssertionKind] {
        state.withLock(\.active)
    }

    func activeKinds() -> Set<HostPowerAssertionKind> {
        state.withLock { Set($0.active.values) }
    }
}
