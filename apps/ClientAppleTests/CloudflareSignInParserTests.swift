import Foundation
import Testing
@testable import VetroClient

@Suite("Cloudflare sign-in address and answer")
struct CloudflareSignInParserTests {
    @Test(
        "A sign-in opens only for a plain host name [control:sign-in-host-strict]",
        arguments: [
            "",
            "mac",
            ".example.com",
            "mac..example.com",
            "-mac.example.com",
            "mac.example.com:8443",
            "person@mac.example.com",
            "mac.example.com/path",
            "mac.example.com?next=other.example.com",
            "mac.example.com#part"
        ]
    )
    func otherHostNamesAreRefused(hostname: String) {
        #expect(throws: CloudflareWebSignInError.invalidHostname) {
            try CloudflareAccessWebSignInParser.buildSignInURL(hostname: hostname, nonce: "nonce")
        }
    }

    @Test("A host name with capital letters, spaces or a dot at its end opens", arguments: [
        " Mac.Example.com ",
        "mac.example.com."
    ])
    func typedHostNameOpens(hostname: String) throws {
        let url = try CloudflareAccessWebSignInParser.buildSignInURL(hostname: hostname, nonce: "nonce")
        #expect(url.host() == "mac.example.com")
    }

    @Test("An answer with a second code or token is refused [control:sign-in-answer-strict]", arguments: [
        ("nonce=first&nonce=first&cf_authorization=a.b.c", CloudflareWebSignInError.nonceMismatch),
        ("nonce=other&cf_authorization=a.b.c", .nonceMismatch),
        ("nonce=first&cf_authorization=a.b.c&cf_authorization=d.e.f", .missingToken)
    ])
    func ambiguousAnswerIsRefused(fragment: String, error: CloudflareWebSignInError) throws {
        let answer = try #require(URL(string: "vetro://cf-access-callback#\(fragment)"))
        #expect(throws: error) {
            try CloudflareAccessWebSignInParser.extractJWT(from: answer, expectedNonce: "first")
        }
    }
}
