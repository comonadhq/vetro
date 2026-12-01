import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite(
    "Client Tailscale Multi-Address Fallback and Disconnect-During-DNS Safety",
    .serialized,
    .timeLimit(.minutes(1))
)
struct ClientTailscaleDialTests {
    @Test("Pairing, reconnect, and check try later verified IPs without re-resolving DNS")
    func multiAddressResolutionFallsBackAcrossVerifiedIPsWithoutSecondDNSLookup() async throws {
        let dnsCalls = Mutex(0)
        let probedHosts = Mutex<[String]>([])
        let billingClient = CountingStoreKitClient()
        let transport = try RecordingRouteTransport(
            failHosts: ["192.168.1.99": .connectionFailed("first IP unreachable")],
            incomingFrames: [makeDialTestWelcomeFrame(hostName: "Dual IP Mac")]
        )
        let store = makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            onProbe: { host in probedHosts.withLock { $0.append(host) } },
            dnsResolver: { host in
                if host == "multi-ip.local" {
                    dnsCalls.withLock { $0 += 1 }
                    return ["192.168.1.99", "192.168.1.44"]
                }
                return []
            }
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let input = ManualPairingInput(
            hostAddress: "multi-ip.local",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "Dual IP Mac"
        )
        let paired = try await store.pairWithManualInput(input)
        #expect(await transport.pairAttempts == [
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "192.168.1.44", port: 54321)
        ])
        #expect(dnsCalls.withLock { $0 } == 1)

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        await store.refreshEntitlement()
        try await store.connect(to: paired)
        #expect(await transport.connectAttempts == [
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "192.168.1.44", port: 54321)
        ])
        #expect(dnsCalls.withLock { $0 } == 2)
        await store.disconnect(reason: "done")

        await store.runConnectionCheck(for: paired, timeoutSeconds: 2.0)
        #expect(probedHosts.withLock { $0 } == ["192.168.1.99", "192.168.1.44"])
        #expect(store.diagnosticResults.first?.status == RouteDiagnosticStatus.reachable(latencyMs: 4))
        #expect(dnsCalls.withLock { $0 } == 3)
    }

    private func makeDialTestStore(
        billingClient: CountingStoreKitClient,
        transport: RecordingRouteTransport,
        onProbe: @escaping @Sendable (String) -> Void,
        dnsResolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                onProbe(host)
                if host == "192.168.1.99" {
                    throw .connectionFailed("first IP unreachable")
                }
                return 4
            },
            hostAddressResolver: dnsResolver
        )
    }
}

private func makeDialTestWelcomeFrame(hostName: String) throws -> WireFrame {
    let payload = try ControlMessage.welcome(
        protocolVersion: ControlMessage.currentProtocolVersion,
        hostName: hostName,
        displays: [DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)],
        inputEnabled: true
    ).encode()
    return try WireFrame(channel: .control, payload: payload)
}
