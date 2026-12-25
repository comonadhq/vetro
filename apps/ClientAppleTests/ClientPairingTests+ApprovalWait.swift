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
        let route = TransportRoute.cloudflareQuickTunnel(hostname: "fallback.trycloudflare.com")
        let expected: ClientPairingError = showsCode
            ? .refused(.notAccepted) : .transportFailed(ConnectionProblem.noAnswer(at: route))
        let payload = try Self.payload(endpoints: ["cfq://fallback.trycloudflare.com"])

        await #expect(throws: expected) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(payload),
                context: Self.tailnetPairingContext(transport: transport)
            )
        }
    }

    @Test("A typed Cloudflare address with no answer asks for the address [control:problem-typed-address]")
    func typedAddressWithNoAnswerAsksForTheAddress() async throws {
        let details = try QRScannerAdapter.parseManualInput(ManualPairingInput(
            hostAddress: "cf://mac.example.com",
            portString: "",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Studio Mac"
        ))
        let transport = FakePairingTransport(pairError: .connectionFailed("no tunnel"), showsCode: false)

        let error = await #expect(throws: ClientPairingError.self) {
            _ = try await QRScannerAdapter().pairHost(
                request: .manual(details),
                context: Self.tailnetPairingContext(transport: transport)
            )
        }

        let text = try #require(error).sentence(forTypedDetails: true)
        #expect(String(localized: text) == "No Mac answers at mac.example.com. Check the address.")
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
