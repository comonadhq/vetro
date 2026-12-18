import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Short Noise Power Action Tests")
@MainActor
struct HostShortPowerActionTests {
    @Test(
        "No-Session short Noise Lock and Sleep run with 0 Sessions [control:host-short-noise-power-action]"
    )
    func noSessionShortNoiseLockAndSleep() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let powerPort = StubHostPowerControlPort(
            lockSucceeds: true,
            lockReadsTrueAfterCalls: 1,
            canSleep: true,
            sleepSucceeds: true
        )
        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let lockID = UUID()
        let lockResult = try await client.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(lockResult == PowerActionResult(requestID: lockID, action: .lock, status: .done))
        #expect(powerPort.lockCallCount() == 1)
        #expect(powerPort.sleepCallCount() == 0)
        #expect(controller.activeSessionID == nil)

        let sleepID = UUID()
        let sleepResult = try await client.sendPowerAction(
            .sleep,
            requestID: sleepID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(sleepResult == PowerActionResult(requestID: sleepID, action: .sleep, status: .done))
        #expect(powerPort.sleepCallCount() == 1)
        #expect(controller.activeSessionID == nil)
    }

    @Test(
        "View-only and untrusted Accessibility refuse short power"
    )
    func viewOnlyAndUntrustedAccessibilityRefuseWithZeroCalls() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let powerPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        controller.isViewOnly = true
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let lockID = UUID()
        let lockRes = try await client.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(lockRes == PowerActionResult(requestID: lockID, action: .lock, status: .refusedViewOnly))
        await controller.stopHosting()

        let untrustedPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let untrustedController = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            powerPort: untrustedPort,
            accessibilityTrusted: false
        )
        try await untrustedController.startHosting(port: 0)
        defer { Task { await untrustedController.stopHosting() } }
        let untrustedListeningPort = try #require(untrustedController.listeningPort)

        let sleepID = UUID()
        let sleepRes = try await client.sendPowerAction(
            .sleep,
            requestID: sleepID,
            host: "127.0.0.1",
            port: untrustedListeningPort,
            hostPublicKey: hostKey.publicKey
        )
        #expect(sleepRes == PowerActionResult(requestID: sleepID, action: .sleep, status: .refusedViewOnly))
        #expect(powerPort.lockCallCount() == 0)
        #expect(powerPort.sleepCallCount() == 0)
        #expect(untrustedPort.lockCallCount() == 0)
        #expect(untrustedPort.sleepCallCount() == 0)
    }

    @Test(
        "Short Noise Lock keeps Session while Sleep ends it cleanly"
    )
    func shortNoiseLockPreservesSessionAndSleepEndsWithHostSleeping() async throws {
        let hostKey = NoisePrivateKey()
        let activeKey = NoisePrivateKey()
        let quickKey = NoisePrivateKey()
        let assertionPort = RecordingPowerAssertionPort()
        let powerPort = StubHostPowerControlPort(
            lockSucceeds: true,
            lockReadsTrueAfterCalls: 1,
            canSleep: true,
            sleepSucceeds: true
        )
        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [activeKey.publicKey, quickKey.publicKey],
            assertionPort: assertionPort,
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)

        let activeClient = try await connectNegotiatedSession(
            clientKey: activeKey,
            hostPublicKey: hostKey.publicKey,
            port: port,
            controller: controller
        )
        defer { Task { await activeClient.close() } }
        let sessionID = try #require(controller.activeSessionID)
        #expect(assertionPort.activeKinds() == [.systemIdleSleep, .displayIdleSleep])

        let quickClient = ClientQuicTransport(clientStaticKey: quickKey)
        let lockID = UUID()
        let lockResult = try await quickClient.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(lockResult == PowerActionResult(requestID: lockID, action: .lock, status: .done))
        #expect(controller.activeSessionID == sessionID)
        #expect(controller.sessionHold.hasSystemHold(for: sessionID))
        #expect(controller.sessionHold.hasDisplayHold(for: sessionID) == false)

        let sleepID = UUID()
        let sleepResult = try await quickClient.sendPowerAction(
            .sleep,
            requestID: sleepID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(sleepResult == PowerActionResult(requestID: sleepID, action: .sleep, status: .done))
        let revokeReason = await readRevokeReason(from: activeClient)
        #expect(revokeReason == .hostSleeping)
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(controller.sessionHold.activeAssertionCount == 0)
    }

    @Test("Session cleanup during short Sleep authorization does not allow a second Sleep")
    func sessionCleanupDuringShortSleepAuthPreventsConcurrentSleep() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let powerPort = StubHostPowerControlPort(canSleep: true, sleepSucceeds: true)
        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            powerPort: powerPort,
            accessibilityTrusted: true
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let (enteredSecondAuth, enteredSecondAuthCont) = AsyncStream<Void>.makeStream()
        let (resumeSecondAuth, resumeSecondAuthCont) = AsyncStream<Void>.makeStream()
        let authCallCounter = CounterBox()
        let firstID = UUID()
        let firstRequest = ShortPowerActionRequest(
            requestID: firstID,
            action: .sleep,
            peerPublicKey: clientKey.publicKey,
            transportKind: .localNetwork,
            isStillAuthorized: {
                let count = authCallCounter.increment()
                if count == 2 {
                    enteredSecondAuthCont.yield()
                    for await _ in resumeSecondAuth {
                        break
                    }
                }
                return true
            }
        )

        let firstTask = Task { @MainActor in
            await controller.handleShortPowerAction(firstRequest)
        }
        for await _ in enteredSecondAuth {
            break
        }
        controller.releaseAllSessionHolds()

        let secondID = UUID()
        let secondRequest = ShortPowerActionRequest(
            requestID: secondID,
            action: .sleep,
            peerPublicKey: clientKey.publicKey,
            transportKind: .localNetwork,
            isStillAuthorized: { true }
        )
        let secondResult = await controller.handleShortPowerAction(secondRequest)
        resumeSecondAuthCont.yield()
        let firstResult = await firstTask.value

        #expect(secondResult == PowerActionResult(requestID: secondID, action: .sleep, status: .refusedNotReady))
        #expect(firstResult == PowerActionResult(requestID: firstID, action: .sleep, status: .done))
        #expect(powerPort.sleepCallCount() == 1)
    }
}

private final class CounterBox: Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var value = 0

    func increment() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

private extension HostShortPowerActionTests {
    func makeController(
        hostKey: NoisePrivateKey,
        pairedKeys: [NoisePublicKey],
        assertionPort: RecordingPowerAssertionPort = RecordingPowerAssertionPort(),
        powerPort: StubHostPowerControlPort,
        accessibilityTrusted: Bool
    ) throws -> HostSessionController {
        let peers = pairedKeys.enumerated().map { index, key in
            PairedPeer(id: "peer-\(index)", name: "iPhone \(index)", publicKey: key, pairedAtUnixSeconds: 1000)
        }
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: peers),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: accessibilityTrusted),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(
                assertionPort: assertionPort,
                powerControlPort: powerPort,
                lockPollInterval: .milliseconds(1),
                lockPollAttempts: 3
            )
        )
    }

    func connectNegotiatedSession(
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        port: UInt16,
        controller: HostSessionController
    ) async throws -> ClientQuicTransport {
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostPublicKey)
        let helloBytes = try ControlMessage.hello(
            HelloPayload(deviceName: "iPad", supportsHEVC: true)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloBytes))
        let welcomeFrame = try await client.receiveFrame()
        guard case .welcome = try ControlMessage.decode(welcomeFrame.payload) else {
            throw NetworkAdapterError.connectionClosed
        }
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    func readRevokeReason(from client: ClientQuicTransport) async -> RevokeSessionReason? {
        for _ in 0 ..< 8 {
            guard let frame = try? await client.receiveFrame() else {
                return nil
            }
            if frame.channel == .control,
               case let .revokeSession(reason)? = try? ControlMessage.decode(frame.payload) {
                return reason
            }
        }
        return nil
    }
}
