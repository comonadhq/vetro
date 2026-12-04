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
        let store = try await makeDialTestStore(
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
    func disconnectDuringTailscaleDNSPreventsSocketOpen() async throws {
        let singleGate = DialDNSGate()
        let recordedGate = DialDNSGate()
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let transport = RecordingRouteTransport()
        let store = try await makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            onProbe: { _ in },
            dnsResolver: { host in
                if host == "single-vetro.tail1a2b3.ts.net" {
                    await singleGate.enterAndWait()
                    return ["100.80.12.5"]
                }
                if host == "recorded-vetro.tail1a2b3.ts.net" {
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
            endpoints: ["ts://single-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let singleRoute = try #require(singleHost.tailscaleRoute)
        let singleTask = Task { @MainActor in
            try await store.connect(
                to: singleHost,
                preferredRoute: singleRoute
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
            endpoints: ["ts://recorded-vetro.tail1a2b3.ts.net"],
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

    @Test("Policy denial stops same-route IP retries while keeping fallback between saved routes")
    func policyDenialStopsSameRouteRetriesWhilePreservingSavedRouteFallback() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let deniedError = NetworkAdapterError.tailscalePeerDenied("login not allowed")
        let fallbackRecord = PairedHostRecord(
            hostName: "Real Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://stale.local:54321", "ts://real-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        let (store, transport) = try await makePolicyDenialFixture(
            deniedError: deniedError,
            fallbackRecord: fallbackRecord
        )

        let deniedInput = ManualPairingInput(
            hostAddress: "ts://denied-vetro.tail1a2b3.ts.net",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Denied Mac"
        )
        do {
            _ = try await store.pairWithManualInput(deniedInput)
            Issue.record("Expected pairing to fail with tailscalePeerDenied")
        } catch {
            if case let .transportFailed(detail) = error {
                #expect(detail.contains("tailscalePeerDenied"))
            } else {
                Issue.record("Unexpected pairing error: \(error)")
            }
        }
        #expect(await transport.pairAttempts == [.init(host: "100.80.12.5", port: TailnetRoute.vetroPort)])

        let deniedRecord = PairedHostRecord(
            hostName: "Denied Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["ts://denied-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        do {
            try await store.connect(to: deniedRecord)
            Issue.record("Expected connect to fail with tailscalePeerDenied")
        } catch {
            #expect(error as? NetworkAdapterError == deniedError)
        }
        #expect(await transport.connectAttempts == [.init(host: "100.80.12.5", port: TailnetRoute.vetroPort)])

        try await store.connect(to: fallbackRecord)
        #expect(await transport.connectAttempts == [
            .init(host: "100.80.12.5", port: TailnetRoute.vetroPort),
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "100.80.12.9", port: TailnetRoute.vetroPort)
        ])
        #expect(try store.activeTransportRoute == .tailnet(TailnetRoute.parse("ts://real-vetro.tail1a2b3.ts.net")))
        await store.disconnect(reason: "done")
    }

    private func makePolicyDenialFixture(
        deniedError: NetworkAdapterError,
        fallbackRecord: PairedHostRecord
    ) async throws -> (WorkspaceStore, RecordingRouteTransport) {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let transport = try RecordingRouteTransport(
            failHosts: [
                "100.80.12.5": deniedError,
                "fd7a:115c:a1e0::5": .connectionFailed("IPv6 unreachable"),
                "192.168.1.99": .unauthorizedPeer,
                "192.168.1.100": .connectionFailed("secondary LAN unreachable")
            ],
            incomingFrames: [makeDialTestWelcomeFrame(hostName: "Real Mac")]
        )
        let store = try await makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            initialHosts: [fallbackRecord],
            onProbe: { _ in },
            dnsResolver: { host in
                switch host {
                case "denied-vetro.tail1a2b3.ts.net": ["100.80.12.5", "fd7a:115c:a1e0::5"]
                case "stale.local": ["192.168.1.99", "192.168.1.100"]
                case "real-vetro.tail1a2b3.ts.net": ["100.80.12.9"]
                default: []
                }
            }
        )
        await store.refreshEntitlement()
        return (store, transport)
    }

    private func makeDialTestStore(
        billingClient: CountingStoreKitClient,
        transport: RecordingRouteTransport,
        initialHosts: [PairedHostRecord] = [],
        onProbe: @escaping @Sendable (String) -> Void,
        dnsResolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for host in initialHosts {
            try await hostStore.saveHost(host)
        }
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        return WorkspaceStore(
            hostStore: hostStore,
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
            hostAddressResolver: dnsResolver,
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) }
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
