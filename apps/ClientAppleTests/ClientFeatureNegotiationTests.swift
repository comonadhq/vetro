import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

private actor FeatureScriptedTransport: ClientTransportSession {
    private let welcomeFeatures: ProtocolFeatureSet
    private var welcomeSent = false
    private(set) var sentHelloPayloads: [HelloPayload] = []
    private var closeContinuation: CheckedContinuation<WireFrame, any Error>?

    init(welcomeFeatures: ProtocolFeatureSet) {
        self.welcomeFeatures = welcomeFeatures
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "111-222"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "111-222"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "111-222"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if frame.channel == .control, case let .hello(hello)? = try? ControlMessage.decode(frame.payload) {
            sentHelloPayloads.append(hello)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !welcomeSent {
            welcomeSent = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 640, height: 360, scaleFactor: 2)
            let payload: Data
            do {
                payload = try ControlMessage.welcome(
                    WelcomePayload(
                        hostName: "Studio Mac",
                        displays: [display],
                        inputEnabled: true,
                        features: welcomeFeatures
                    )
                ).encode()
                return try WireFrame(channel: .control, payload: payload)
            } catch {
                throw .protocolViolation(error)
            }
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                closeContinuation = continuation
            }
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        closeContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        closeContinuation = nil
    }
}

@MainActor
@Suite("Client Protocol v11 Feature Set Negotiation")
struct ClientFeatureNegotiationTests {
    @Test("Client sends local features, computes intersection on welcome, and clears on disconnect")
    func clientNegotiatesFeaturesOnInitialConnectAndClearsOnDisconnect() async throws {
        let hostKey = NoisePrivateKey()
        let hostOnlyBit = ProtocolFeatureSet(rawValue: UInt64(1) << 18)
        let sharedFutureBit = ProtocolFeatureSet(rawValue: UInt64(1) << 19)
        let clientOnlyBit = ProtocolFeatureSet(rawValue: UInt64(1) << 20)

        let hostFeatures = ProtocolFeatureSet.v1Baseline.union(hostOnlyBit).union(sharedFutureBit)
        let clientFeatures = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit).union(clientOnlyBit)
        let expected = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)

        let transport = FeatureScriptedTransport(welcomeFeatures: hostFeatures)
        let hostStore = PairedHostStore(backend: InMemoryClientKeychainBackend())
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.40:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)

        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            groupStore: DeviceGroupStore(backend: InMemoryClientKeychainBackend()),
            cloudflareAuthStore: CloudflareAuthStore(backend: InMemoryClientKeychainBackend()),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        store.localProtocolFeatures = clientFeatures
        await store.loadPairedHosts()
        try await store.connect(to: record)

        let deadline = ContinuousClock.now + .seconds(3)
        while !store.connectionState.isConnected, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.connectionState.isConnected)
        #expect(await transport.sentHelloPayloads.first?.features == clientFeatures)
        #expect(store.negotiatedProtocolFeatures == expected)
        #expect(store.sessionStateMachine.negotiatedFeatures == expected)

        await store.disconnect(reason: "done")
        #expect(store.negotiatedProtocolFeatures == nil)
    }

    @Test("Failover route dialer carries local features in hello and preserves negotiated features from welcome")
    func failoverDialerPreservesNegotiatedFeatures() async throws {
        let hostKey = NoisePrivateKey()
        let hostOnlyBit = ProtocolFeatureSet(rawValue: UInt64(1) << 21)
        let sharedFutureBit = ProtocolFeatureSet(rawValue: UInt64(1) << 22)
        let hostFeatures = ProtocolFeatureSet.v1Baseline.union(hostOnlyBit).union(sharedFutureBit)
        let clientFeatures = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)
        let expected = ProtocolFeatureSet.v1Baseline.union(sharedFutureBit)

        let transport = FeatureScriptedTransport(welcomeFeatures: hostFeatures)
        let dialer = makeFailoverDialer(transport: transport, localFeatures: clientFeatures)
        let context = makeFailoverContext(hostKey: hostKey)

        let outcome = await dialer.runFailoverCycle(context: context)
        guard case let .connected(session) = outcome else {
            Issue.record("Expected failover connect, got \(outcome)")
            return
        }
        #expect(await transport.sentHelloPayloads.first?.features == clientFeatures)
        #expect(session.welcome.features == hostFeatures)

        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: InMemoryClientKeychainBackend()),
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            groupStore: DeviceGroupStore(backend: InMemoryClientKeychainBackend()),
            cloudflareAuthStore: CloudflareAuthStore(backend: InMemoryClientKeychainBackend()),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        store.localProtocolFeatures = clientFeatures
        let machine = try store.makeNegotiatedFailoverStateMachine(
            peerID: hostKey.publicKey.hexString,
            welcome: session.welcome
        )
        #expect(machine.negotiatedFeatures == expected)
        await session.transport.close()
    }

    private func makeFailoverDialer(
        transport: FeatureScriptedTransport,
        localFeatures: ProtocolFeatureSet
    ) -> ClientRouteDialer {
        ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in transport },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 3 },
            dualWSSCheckProber: nil,
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { host in [host] },
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
            cloudflareAuthProvider: { _ in .none },
            localProtocolFeatures: localFeatures
        )
    }

    private func makeFailoverContext(hostKey: NoisePrivateKey) -> FailoverCycleContext {
        FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.publicKey.hexString,
                endpoints: ["lan://192.168.1.40:54321"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: nil
            ),
            hostKey: hostKey.publicKey,
            discoveredHosts: [],
            config: FailoverConfiguration(
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.2,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            ),
            isValid: { true },
            hostAllowance: { .personal },
            onAttemptingRoute: { _ in }
        )
    }
}
