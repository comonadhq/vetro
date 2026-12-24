import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension ClientPairingTests {
    @Test(
        "A pairing that ends after the code asks for a new one and keeps none for later [control:client-used-code]",
        arguments: [true, false]
    )
    func pairingThatEndsAfterTheCodeAsksForANewOne(showsCode: Bool) async throws {
        let transport = FakePairingTransport(pairError: .requestTimedOut, showsCode: showsCode)
        let expected: ClientPairingError = showsCode ? .refused(.notAccepted) : .unreached
        let payload = try Self.payload(endpoints: ["cfq://fallback.trycloudflare.com"])

        await #expect(throws: expected) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(payload),
                context: Self.tailnetPairingContext(transport: transport)
            )
        }
    }

    @Test("A denial by Tailscale before the code does not hide the request for a new one")
    func earlierDenialDoesNotHideTheRequestForANewCode() async throws {
        let transport = FakePairingTransport(
            pairError: .tailscalePeerDenied("login not allowed"),
            quickTunnelError: .connectionClosed
        )
        let payload = try Self.payload(endpoints: [
            "ts://studio-vetro.tail1a2b3.ts.net", "cfq://fallback.trycloudflare.com"
        ])

        await #expect(throws: ClientPairingError.refused(.notAccepted)) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(payload),
                context: Self.tailnetPairingContext(transport: transport)
            )
        }
    }
}
