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

    @Test("Disconnect during Tailscale hostname DNS prevents stale socket open on single and recorded dial paths")
    func disconnectDuringTailscaleDNSPreventsSocketOpen() async {
        let singleGate = DialDNSGate()
        let recordedGate = DialDNSGate()
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let transport = RecordingRouteTransport()
        let store = makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            onProbe: { _ in },
            dnsResolver: { host in
                if host == "single.ts.net" {
                    await singleGate.enterAndWait()
                    return ["100.80.12.5"]
                }
                if host == "recorded.ts.net" {
                    await recordedGate.enterAndWait()
                    return ["100.80.12.6"]
                }
                return []
            }
        )
        await store.refreshEntitlement()

        let singleHost = PairedHostRecord(
            hostName: "Single TS Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["ts://single.ts.net:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let singleTask = Task { @MainActor in
            try await store.connect(
                to: singleHost,
                preferredRoute: .tailscaleDirect(host: "single.ts.net", port: 54321)
            )
        }
        await singleGate.waitUntilEntered()
        await store.disconnect(reason: "user cancelled")
        await singleGate.release()
        _ = try? await singleTask.value
        #expect(await transport.connectAttempts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.operationState == .idle)

        let recordedHost = PairedHostRecord(
            hostName: "Recorded TS Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["ts://recorded.ts.net:54321"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        let recordedTask = Task { @MainActor in
            try await store.connect(to: recordedHost)
        }
        await recordedGate.waitUntilEntered()
        await store.disconnect(reason: "user cancelled")
        await recordedGate.release()
        _ = try? await recordedTask.value
        #expect(await transport.connectAttempts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.operationState == .idle)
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

private actor DialDNSGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { enteredWaiter = $0 }
        }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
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
