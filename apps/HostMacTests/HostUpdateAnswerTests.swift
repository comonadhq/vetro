import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@MainActor
@Suite("Answers about an update that wait", .timeLimit(.minutes(1)))
struct HostUpdateAnswerTests {
    @Test("On a full connection, the next check waits for the answer before it [control:host-update-one-waits]")
    func nextCheckWaitsForTheAnswer() async throws {
        let (hostKey, phoneKey) = (NoisePrivateKey(), NoisePrivateKey())
        let driver = ScriptedRemoteUpdateDriver()
        let host = try makeHost(hostKey: hostKey, phone: phoneKey.publicKey, driver: driver)
        try await host.startHosting(port: 0)
        let phone = ClientQuicTransport(clientStaticKey: phoneKey)
        _ = try await phone.connect(
            host: "127.0.0.1",
            port: #require(host.listeningPort),
            hostPublicKey: hostKey.publicKey
        )
        _ = try await sendHelloAndAwaitWelcome(on: phone, deviceName: "iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }
        let check = try WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode())
        let fullConnection = HostBoundedPauseGate()

        try await phone.sendFrame(check)
        try await waitUntilMain { driver.startCheckCalls == 1 }
        try await #require(host.sessionArbiter)
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                await fullConnection.pauseOnce()
                try await proceed()
            }
        try await fullConnection.releasingOnExit {
            driver.emitEvent(.upToDate)
            #expect(await fullConnection.waitUntilEntered())
            try await phone.sendFrame(check)
            try await Task.sleep(for: .milliseconds(50))
            #expect(driver.startCheckCalls == 1)
        }
        try await waitUntilMain { driver.startCheckCalls == 2 }

        await phone.close()
        await host.stopHosting()
    }

    private func makeHost(
        hostKey: NoisePrivateKey,
        phone: NoisePublicKey,
        driver: ScriptedRemoteUpdateDriver
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "phone", name: "iPhone", publicKey: phone, pairedAtUnixSeconds: 1000)
            ]),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(auditLog: InMemoryCareAuditLog()),
            remoteUpdateDriver: driver
        )
    }
}
