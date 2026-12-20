import CryptoNoise
import Foundation
import Testing

@Suite("PairingPayload Wake MAC Support")
struct PairingPayloadWakeMACTests {
    @Test(
        "PairingPayload v2 round-trips optional unicast mac parameters [control:pairing-wake-mac]"
    )
    func pairingPayloadWakeMACRoundTripAndValidation() throws {
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let now: Int64 = 1_700_000_000

        let withoutMAC = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: now + 120,
            endpoints: ["192.168.1.20:51234"],
            hostName: "Studio Mac"
        )
        let legacyURI = withoutMAC.encodeURI()
        #expect(!legacyURI.contains("&mac="))
        let decodedLegacy = try PairingPayload.decodeURI(legacyURI, nowUnixSeconds: now)
        #expect(decodedLegacy.wakeMACAddresses.isEmpty)

        let withMACs = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: now + 120,
            endpoints: ["192.168.1.20:51234"],
            hostName: "Studio Mac",
            wakeMACAddresses: ["AA-BB-CC-DD-EE-01", "02:11:22:33:44:55"]
        )
        let uriWithMAC = withMACs.encodeURI()
        let decodedWithMAC = try PairingPayload.decodeURI(uriWithMAC, nowUnixSeconds: now)
        #expect(decodedWithMAC.wakeMACAddresses == ["aa:bb:cc:dd:ee:01", "02:11:22:33:44:55"])

        #expect(throws: NoiseError.self) {
            _ = try PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: now + 120,
                endpoints: ["192.168.1.20:51234"],
                hostName: "Studio Mac",
                wakeMACAddresses: ["ff:ff:ff:ff:ff:ff"]
            )
        }
        #expect(throws: NoiseError.self) {
            _ = try PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: now + 120,
                endpoints: ["192.168.1.20:51234"],
                hostName: "Studio Mac",
                wakeMACAddresses: ["02:11:22:33:44:55", "02-11-22-33-44-55"]
            )
        }
        #expect(throws: NoiseError.self) {
            _ = try PairingPayload.decodeURI(legacyURI + "&mac=", nowUnixSeconds: now)
        }
    }
}
