import Foundation
import Testing
@testable import CryptoNoise

@Suite("Pairing payload v2 grammar")
struct PairingPayloadV2Tests {
    private static let nowUnixSeconds: Int64 = 1_999_999_000
    private static let lanEndpoint = "lan://192.168.1.20:52311"
    private static let tailnetEndpoint = "ts://studio-vetro.tail1a2b3.ts.net"

    @Test("Encoded keys equal the v2 allowlist and no value starts with tskey- [control:pairing-v2-grammar]")
    func encodedKeysEqualV2Allowlist() throws {
        let fullItems = try Self.queryItems(of: Self.makePayload().encodeURI())
        let minimalItems = try Self.queryItems(
            of: Self.makePayload(stableNodeID: nil, signerLoginName: nil).encodeURI()
        )

        #expect(fullItems.map(\.name) == ["v", "k", "p", "e", "ep", "n", "nid", "acct"])
        #expect(minimalItems.map(\.name) == ["v", "k", "p", "e", "ep", "n"])
        #expect(fullItems.first == URLQueryItem(name: "v", value: "2"))
        let values = (fullItems + minimalItems).flatMap { ($0.value ?? "").split(separator: ",") }
        #expect(!values.contains { $0.lowercased().hasPrefix("tskey-") })
    }

    @Test("A URI of another version fails on its version before any other field", arguments: [1, 3])
    func otherVersionFailsBeforeFieldChecks(version: Int) {
        #expect(throws: NoiseError.unsupportedPairingVersion(version)) {
            try PairingPayload.decodeURI("vetro://pair?v=\(version)&n=Studio", nowUnixSeconds: Self.nowUnixSeconds)
        }
    }

    @Test(
        "A code with a second field of the same name or an extra part is refused [control:pairing-code-strict]",
        arguments: [
            ("vetro://pair?", "vetro://pair?v=2&"),
            ("vetro://pair?", "vetro://pair?n&"),
            ("vetro://pair?", "vetro://pair?%6E=Other&"),
            ("vetro://pair?", "vetro://pair/more?"),
            ("vetro://pair?", "vetro://user@pair?"),
            ("vetro://pair?", "vetro://user:word@pair?"),
            ("vetro://pair?", "vetro://pair:80?"),
            ("&n=Studio", "&n=Studio#more")
        ]
    )
    func ambiguousCodeIsRefused(part: String, replacement: String) throws {
        let code = try Self.makePayload(stableNodeID: nil, signerLoginName: nil).encodeURI()
        let changed = code.replacingOccurrences(of: part, with: replacement)
        try #require(changed != code)

        #expect {
            try PairingPayload.decodeURI(changed, nowUnixSeconds: Self.nowUnixSeconds)
        } throws: { error in
            guard case .invalidPairingPayload = error as? NoiseError else {
                return false
            }
            return true
        }
    }

    @Test("A code that a share sheet wrote with a slash still opens")
    func codeWithASlashOpens() throws {
        let payload = try Self.makePayload()
        let shared = payload.encodeURI().replacingOccurrences(of: "vetro://pair?", with: "vetro://pair/?")

        #expect(try PairingPayload.decodeURI(shared, nowUnixSeconds: Self.nowUnixSeconds) == payload)
    }

    @Test("A code of a later version with other parts still asks for an update")
    func laterVersionIsReadFirst() {
        #expect(throws: NoiseError.unsupportedPairingVersion(3)) {
            try PairingPayload.decodeURI("vetro://pair/more?v=3&k=a&k=b#part", nowUnixSeconds: Self.nowUnixSeconds)
        }
    }

    @Test("A payload with each field survives an encode and decode", arguments: [
        ("nTk3c9CNTRL", "owner@example.com"),
        (String(repeating: "N", count: 64), String(repeating: "é", count: 127))
    ])
    func fullPayloadRoundTrips(stableNodeID: String, signerLoginName: String) throws {
        let payload = try Self.makePayload(stableNodeID: stableNodeID, signerLoginName: signerLoginName)

        let decoded = try PairingPayload.decodeURI(payload.encodeURI(), nowUnixSeconds: Self.nowUnixSeconds)

        #expect(decoded == payload)
        #expect(decoded.stableNodeID == stableNodeID)
        #expect(decoded.signerLoginName == signerLoginName)
    }

    @Test("A field value that starts with tskey- is rejected as a tailnet auth key", arguments: [
        ("TSKEY-auth-k1", [lanEndpoint], "owner@example.com"),
        ("Studio", [lanEndpoint, "tskey-auth-k1"], "owner@example.com"),
        ("Studio", [lanEndpoint], "tskey-client-k1")
    ])
    func tailnetAuthKeyValueRejected(hostName: String, endpoints: [String], signerLoginName: String) {
        #expect(throws: NoiseError.invalidPairingPayload("field value must not be a tailnet auth key")) {
            try Self.makePayload(hostName: hostName, endpoints: endpoints, signerLoginName: signerLoginName)
        }
    }

    @Test("A stable node ID outside 1 to 64 ASCII letters or digits is rejected", arguments: [
        "",
        String(repeating: "n", count: 65),
        "nödeCNTRL"
    ])
    func invalidStableNodeIDRejected(stableNodeID: String) {
        #expect(throws: NoiseError.invalidPairingPayload("stable node ID must be 1 to 64 ASCII letters or digits")) {
            try Self.makePayload(stableNodeID: stableNodeID)
        }
    }

    @Test(
        "A signer login name that is empty, over 254 UTF-8 bytes, or holds a space, control or comma is rejected",
        arguments: [
            "",
            String(repeating: "é", count: 127) + "a",
            "owner co@example.com",
            "owner\u{7}@example.com",
            "owner,co@example.com"
        ]
    )
    func invalidSignerLoginNameRejected(signerLoginName: String) {
        let expected = NoiseError.invalidPairingPayload(
            "signer login name must be 1 to 254 UTF-8 bytes with no whitespace, control character or comma"
        )
        #expect(throws: expected) {
            try Self.makePayload(signerLoginName: signerLoginName)
        }
    }

    @Test("An unknown field is ignored")
    func unknownFieldIgnored() throws {
        let payload = try Self.makePayload()

        let decoded = try PairingPayload.decodeURI(
            payload.encodeURI() + "&relay=eu-west",
            nowUnixSeconds: Self.nowUnixSeconds
        )

        #expect(decoded == payload)
    }

    private static func makePayload(
        hostName: String = "Studio",
        endpoints: [String] = [lanEndpoint, tailnetEndpoint],
        stableNodeID: String? = "nTk3c9CNTRL",
        signerLoginName: String? = "owner@example.com"
    ) throws(NoiseError) -> PairingPayload {
        try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2_000_000_000,
            endpoints: endpoints,
            hostName: hostName,
            stableNodeID: stableNodeID,
            signerLoginName: signerLoginName
        )
    }

    private static func queryItems(of uri: String) -> [URLQueryItem] {
        URLComponents(string: uri)?.queryItems ?? []
    }
}
