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
