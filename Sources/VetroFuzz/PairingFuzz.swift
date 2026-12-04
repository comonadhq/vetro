import CryptoNoise
import Foundation

struct PairingFuzz {
    static let streamSalt: UInt64 = 0x7061_6972_696E_6732
    private static let nowUnixSeconds: Int64 = 1_700_000_000
    private static let queryKeys: Set<String> = ["v", "k", "p", "e", "ep", "n", "nid", "acct"]
    private static let hostNameAlphabet = Array("abcXYZ019 &=+%#,é'-")
    private static let endpointAlphabet = Array("abcxyz019:/.[]-_&=+%#é")
    private static let stableNodeIDAlphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    private static let signerLoginNameAlphabet = Array("abcXYZ019@._-+&=é")
    private static let mutationAlphabet = Array("v=&,%2-tskey019abfACF:/.@".utf8)

    private let hostKey: NoisePublicKey
    private let psk: NoisePreSharedKey
    private let seeds: [[UInt8]]

    init(rng: inout SplitMix64) throws(NoiseError) {
        let hostKey = try NoisePublicKey(rawBytes: Self.keyBytes(rng: &rng))
        let psk = try NoisePreSharedKey(rawBytes: Self.keyBytes(rng: &rng))
        self.hostKey = hostKey
        self.psk = psk
        let expiresAt = Self.nowUnixSeconds + 120
        let seedPayloads = try [
            PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: expiresAt,
                endpoints: ["lan://192.168.1.20:52311", "ts://studio-vetro.tail1a2b3.ts.net"],
                hostName: "Studio",
                stableNodeID: "nTk3c9CNTRL",
                signerLoginName: "owner@example.com"
            ),
            PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: expiresAt,
                endpoints: ["lan://10.0.0.5:7443"],
                hostName: "Mac Mini"
            ),
            PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: expiresAt,
                endpoints: [
                    "lan://[fe80::1]:7443",
                    "ts://mini-vetro.tail9z.ts.net",
                    "cf://mac.example.com",
                    "cfq://quick-fox.trycloudflare.com"
                ],
                hostName: "Mac & Co",
                stableNodeID: "n9",
                signerLoginName: "alice@github"
            )
        ]
        seeds = seedPayloads.map { Array($0.encodeURI().utf8) }
    }

    func roundTripGeneratedPayload(rng: inout SplitMix64) {
        let endpointCount = 1 + rng.nextIndex(below: PairingPayload.maxEndpoints)
        let endpoints = (0 ..< endpointCount).map { _ in
            rng.nextString(from: Self.endpointAlphabet, maxLength: 64)
        }
        let hostNameMiddle = rng.nextString(
            from: Self.hostNameAlphabet,
            maxLength: PairingPayload.maxHostNameLength - 2
        )
        let stableNodeID = rng.next() & 1 == 0
            ? nil
            : rng.nextString(from: Self.stableNodeIDAlphabet, maxLength: PairingPayload.maxStableNodeIDLength)
        let signerLoginName = rng.next() & 1 == 0
            ? nil
            : rng.nextString(
                from: Self.signerLoginNameAlphabet,
                maxLength: PairingPayload.maxSignerLoginNameByteCount / 2
            )
        let expiresAt = Self.nowUnixSeconds + 1 + Int64(rng.nextIndex(below: 1_000_000))
        do {
            let payload = try PairingPayload(
                hostPublicKey: hostKey,
                preSharedKey: psk,
                expiresAtUnixSeconds: expiresAt,
                endpoints: endpoints,
                hostName: "M" + hostNameMiddle + "c",
                stableNodeID: stableNodeID,
                signerLoginName: signerLoginName
            )
            Self.checkRoundTrip(payload)
        } catch {
            preconditionFailure("Generated pairing payload was rejected: \(error).")
        }
    }

    func decodeMutatedSeed(rng: inout SplitMix64) -> Int {
        var bytes = seeds[rng.nextIndex(below: seeds.count)]
        for _ in 0 ... rng.nextIndex(below: 4) {
            let position = rng.nextIndex(below: bytes.count + 1)
            let byte = rng.next() & 1 == 0
                ? Self.mutationAlphabet[rng.nextIndex(below: Self.mutationAlphabet.count)]
                : UInt8(truncatingIfNeeded: rng.next())
            switch rng.nextIndex(below: 3) {
            case 0 where position < bytes.count:
                bytes[position] = byte
            case 1:
                bytes.insert(byte, at: position)
            case 2 where position < bytes.count:
                bytes.remove(at: position)
            default:
                break
            }
        }
        guard let text = String(bytes: bytes, encoding: .utf8),
              let payload = try? PairingPayload.decodeURI(text, nowUnixSeconds: Self.nowUnixSeconds)
        else {
            return 0
        }
        Self.checkRoundTrip(payload)
        return 1
    }

    private static func keyBytes(rng: inout SplitMix64) -> Data {
        Data((0 ..< 32).map { _ in UInt8(truncatingIfNeeded: rng.next()) })
    }

    private static func checkRoundTrip(_ payload: PairingPayload) {
        let uri = payload.encodeURI()
        let keys = Set((URLComponents(string: uri)?.queryItems ?? []).map(\.name))
        precondition(keys.isSubset(of: queryKeys), "Pairing encoder emitted a key outside the v2 allowlist: \(uri).")
        precondition(
            keys.contains("nid") == (payload.stableNodeID != nil)
                && keys.contains("acct") == (payload.signerLoginName != nil),
            "Pairing encoder optional keys do not match the payload: \(uri)."
        )
        let decoded = try? PairingPayload.decodeURI(uri, nowUnixSeconds: nowUnixSeconds)
        precondition(decoded == payload, "PairingPayload round-trip law failed for \(uri).")
    }
}
