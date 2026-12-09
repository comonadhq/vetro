import Foundation
import TransportCore

struct CloudflareSignInFuzz {
    static let streamSalt: UInt64 = 0x6366_7369_676E_696E
    private static let urlAlphabet = Array("https:/dash.cloudflare.com/argotunnel?callback=login.org#&@:%é09".utf8)
    private static let validSignInSeed =
        "https://dash.cloudflare.com/argotunnel?aud=&callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fabc123"
    private static let pemAlphabet = Array("-----BEGIN END ARGO TUNNEL TOKEN CERTIFICATE{}\":,A-Za-z0-9+/=\n".utf8)

    private let validPEMSeed: [UInt8]
    private let validCredsSeed: [UInt8]

    init() {
        precondition(
            Self.checkSignInURLLaw(Self.validSignInSeed),
            "The valid Cloudflare sign-in URL seed failed the parser."
        )
        let tokenJSON = #"{"zoneID":"z1","accountID":"a1","apiToken":"tok-secret-123"}"#
        let pem = """
        -----BEGIN ARGO TUNNEL TOKEN-----
        \(Data(tokenJSON.utf8).base64EncodedString())
        -----END ARGO TUNNEL TOKEN-----
        """
        validPEMSeed = Array(pem.utf8)
        let secret = Data(repeating: 0x5A, count: 32).base64EncodedString()
        let creds = #"{"AccountTag":"acct1","TunnelSecret":"\#(secret)","#
            + #""TunnelID":"11111111-2222-3333-4444-555555555555"}"#
        validCredsSeed = Array(creds.utf8)
    }

    static func checkSignInURLLaw(_ text: String) -> Bool {
        guard case let .success(url) = parseCloudflaredSignInURL(text) else {
            return false
        }
        precondition(
            text.hasPrefix("https://dash.cloudflare.com/argotunnel?")
                && !text.contains("#")
                && url.host == "dash.cloudflare.com"
                && url.path == "/argotunnel"
                && url.absoluteString == text,
            "Cloudflare sign-in URL parser accepted an unpinned URL: \(text)"
        )
        return true
    }

    func fuzzMutatedSignInURL(rng: inout SplitMix64) -> Int {
        let bytes = rng.mutate(Array(Self.validSignInSeed.utf8), alphabet: Self.urlAlphabet)
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            return 0
        }
        return Self.checkSignInURLLaw(text) ? 1 : 0
    }

    func fuzzMutatedOriginCert(rng: inout SplitMix64) -> Int {
        let bytes = rng.mutate(validPEMSeed, alphabet: Self.pemAlphabet)
        guard let pem = String(bytes: bytes, encoding: .utf8),
              case let .success(parsed) = parseOriginCertPEM(pem) else {
            return 0
        }
        precondition(
            !parsed.zoneID.isEmpty && !parsed.accountID.isEmpty && !parsed.apiToken.isEmpty,
            "Parsed origin cert had empty required field."
        )
        precondition(
            !String(describing: parsed).contains(parsed.apiToken),
            "EphemeralCloudflareOriginCert description leaked apiToken."
        )
        return 1
    }

    func fuzzMutatedCredentials(rng: inout SplitMix64) -> Int {
        let bytes = rng.mutate(validCredsSeed, alphabet: Self.pemAlphabet)
        guard case let .success(creds) = CloudflareTunnelCredentials.decode(from: Data(bytes)) else {
            return 0
        }
        precondition(
            !String(describing: creds).contains(creds.tunnelSecret),
            "CloudflareTunnelCredentials description leaked tunnelSecret."
        )
        if let reencoded = try? creds.encodedJSONString() {
            precondition(
                CloudflareTunnelCredentials.decode(from: Data(reencoded.utf8)) == .success(creds),
                "CloudflareTunnelCredentials round-trip law failed."
            )
        }
        return 1
    }
}
