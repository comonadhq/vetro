import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Protocol v11 Feature Set Negotiation")
struct HostFeatureNegotiationTests {
    @Test("Host advertises local features in welcome, intersects with hello, and clears state on disconnect")
    func hostNegotiatesFeaturesWithSparkleFutureBitsAndClearsOnDisconnect() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let sparkleOnlyBit = ProtocolFeatureSet(rawValue: UInt64(1) << 12)
        let sharedFutureBit = ProtocolFeatureSet(rawValue: UInt64(1) << 40)
        let hostBaseline = ProtocolFeatureSet.v1Baseline.subtracting([.onlyThisDisplay, .blackScreens])
        let hostFeatures = hostBaseline.union(sparkleOnlyBit).union(sharedFutureBit)
        let clientFeatures = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)
        let expected = hostBaseline.union(sharedFutureBit)

        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            localProtocolFeatures: hostFeatures
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        let helloBytes = try ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloBytes))

        let welcomeFrame = try await client.receiveFrame()
        guard case let .welcome(welcome) = try ControlMessage.decode(welcomeFrame.payload) else {
            Issue.record("Expected welcome control frame after hello")
            return
        }
        #expect(welcome.protocolVersion == ControlMessage.currentProtocolVersion)
        #expect(welcome.features == hostFeatures)

        try await waitUntilMain { controller.activeSessionWelcomeSent }
        #expect(await controller.activeNegotiatedFeatures() == expected)
        let sessionID = try #require(controller.activeSessionID)
        #expect(await controller.sessionArbiter?.negotiatedFeatures(for: sessionID) == expected)

        await client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(await controller.activeNegotiatedFeatures() == nil)
    }
}
