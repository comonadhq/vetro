import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import VetroClient

extension ClientPairingTests {
    static let hostsWithASecondMeaning = [
        "person@192.168.1.10",
        "192.168.1.10/more?x#y",
        "192.168.1.10#x",
        "192.168.1.10%x@other",
        "1%39.1.1.1"
    ]

    @Test(
        "An address with no scheme and a second meaning is refused in a code [control:code-address-strict]",
        arguments: hostsWithASecondMeaning
    )
    func codeAddressWithASecondMeaningIsRefused(host: String) {
        #expect(throws: ClientPairingError.invalidQRCode("invalid route endpoint")) {
            _ = try QRScannerAdapter.parseTransportRoute("\(host):54321")
        }
    }

    @Test(
        "A typed address with a second meaning is refused [control:typed-address-strict]",
        arguments: hostsWithASecondMeaning + ["studio.local,192.168.1.10"]
    )
    func typedAddressWithASecondMeaningIsRefused(host: String) {
        let refusal = ClientPairingError.invalidManualInput(
            "This address is not correct. Copy it from Vetro on the Mac."
        )
        #expect(throws: refusal) {
            _ = try QRScannerAdapter.parseManualInput(Self.typedDetails(host: host))
        }
    }

    @Test("A plain address with no scheme stays valid in a code and when a person types it", arguments: [
        ("192.168.1.10", "192.168.1.10"),
        ("[::1]", "::1"),
        ("Büro-Mac.local", "Büro-Mac.local"),
        ("xn--bro-hoa.example.de", "xn--bro-hoa.example.de")
    ])
    func plainAddressStaysValid(written: String, host: String) throws {
        let route = TransportRoute.localNetwork(host: host, port: 54321)

        #expect(try QRScannerAdapter.parseTransportRoute("\(written):54321") == route)
        #expect(try QRScannerAdapter.parseManualInput(Self.typedDetails(host: written)).route == route)
    }

    private static func typedDetails(host: String) -> ManualPairingInput {
        ManualPairingInput(
            hostAddress: host,
            portString: "54321",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Studio Mac"
        )
    }
}
