import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

extension ClientPairingTests {
    @Test("A failed LAN pairing dial gives the remote route denial, but an unresolved tailnet route keeps the failure")
    func failedPairingDialGivesTheRouteDenial() async throws {
        let lan = "lan://192.168.1.40:54321"
        let transport = FakePairingTransport(pairError: .requestTimedOut)
        let extraHostPayload = try Self.payload(endpoints: [lan, studioTailnetEndpoint])
        let includedHostPayload = try Self.payload(endpoints: [lan, studioTailnetEndpoint, "cf://studio.example.com"])

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(extraHostPayload),
                context: Self.tailnetPairingContext(transport: transport) { _ in .free(.extra) }
            )
        }
        let unresolvedTailnetError = await #expect(throws: ClientPairingError.self) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(includedHostPayload),
                context: Self.tailnetPairingContext(
                    transport: transport,
                    tailnetDialEndpoint: { _ in nil },
                    hostAllowance: { _ in .free(.included) }
                )
            )
        }
        guard case .transportFailed? = unresolvedTailnetError else {
            Issue.record("Expected a transport failure, got \(String(describing: unresolvedTailnetError))")
            return
        }
        #expect(await transport.pairCalls.map(\.host) == ["192.168.1.40", "192.168.1.40"])
    }

    @Test("On Free, an unresolved LAN name still lets the Cloudflare route of the QR open its upgrade prompt")
    func unresolvedLANNameKeepsTheCloudflareDenial() async throws {
        let backend = FakeClientKeychainBackend()
        let context = PairingExecutionContext(
            hostStore: PairedHostStore(backend: backend),
            identityStore: ClientIdentityStore(backend: backend),
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in .free(.included) },
            hostAddressResolver: { _ in [] },
            transportFactory: { _ in FakePairingTransport(pairError: .requestTimedOut) }
        )
        let payload = try Self.payload(endpoints: ["lan://studio-mac.local:54321", "cf://studio.example.com"])

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            _ = try await QRScannerAdapter().pairHost(request: .qr(payload), context: context)
        }
    }

    @Test("Saving a known Host keeps its first pairing time and its group, and takes the new routes")
    func savingAKnownHostKeepsItsFirstPairingTimeAndGroup() async throws {
        let store = PairedHostStore(backend: FakeClientKeychainBackend())
        let key = NoisePrivateKey().publicKey.hexString
        try await store.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: key,
            endpoints: [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            groupID: "desk"
        ))

        let saved = try await store.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: key,
            endpoints: ["lan://192.168.1.30:54321"],
            pairedAtUnixSeconds: 3000,
            lastConnectedAtUnixSeconds: 3000
        ))

        #expect(saved.pairedAtUnixSeconds == 1000)
        #expect(saved.groupID == "desk")
        #expect(try await store.loadHosts() == [saved])
        #expect(saved.endpoints == ["lan://192.168.1.30:54321"])
    }

    @Test("A lapse while the Mac approves a tailnet pairing saves no Host and gives the route denial")
    func lapseDuringApprovalSavesNoHost() async throws {
        let allowance = Mutex(HostAllowance.personal)
        let transport = RecordingRouteTransport(onAttemptHost: { _ in allowance.withLock { $0 = .free(.extra) } })
        let context = Self.tailnetPairingContext(transport: transport) { _ in allowance.withLock { $0 } }
        let payload = try Self.payload(endpoints: [studioTailnetEndpoint])

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.extraHost)) {
            _ = try await QRScannerAdapter().pairHost(request: .qr(payload), context: context)
        }
        #expect(await transport.pairAttempts == [.init(host: "100.80.0.10", port: 54321)])
        #expect(try await context.hostStore.loadHosts().isEmpty)
    }

    private static func payload(endpoints: [String]) throws -> PairingPayload {
        try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: endpoints,
            hostName: "Studio Mac"
        )
    }
}
