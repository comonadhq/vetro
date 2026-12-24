import AuthenticationServices
import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("Cloudflare sign-in on the phone")
struct CloudflareAccessWebSignInTests {
    private let nonce = "nonce-0123456789abcdef"

    @Test("The phone reads the token only from the fragment [control:client-cf-fragment-token]", arguments: [
        "vetro://cf-access-callback?cf_authorization=a.b.c&nonce=nonce-0123456789abcdef",
        "vetro://cf-access-callback#token=a.b.c&nonce=nonce-0123456789abcdef"
    ])
    func phoneReadsTheTokenOnlyFromTheFragment(callback: String) throws {
        let refused = try #require(URL(string: callback))
        #expect(throws: CloudflareWebSignInError.missingToken) {
            _ = try CloudflareAccessWebSignInParser.extractJWT(from: refused, expectedNonce: nonce)
        }
        let accepted = try #require(URL(string: "vetro://cf-access-callback#cf_authorization=a.b.c&nonce=\(nonce)"))
        #expect(try CloudflareAccessWebSignInParser.extractJWT(from: accepted, expectedNonce: nonce) == "a.b.c")
    }

    @Test("The sign-in leaves no cookie in Safari [control:client-cf-private-session]")
    func signInLeavesNoCookieInSafari() throws {
        let session = try SystemCloudflareWebSignIn.makeSession(
            url: #require(URL(string: "https://mac.example.com/v1/auth/callback")),
            callbackScheme: "vetro"
        ) { _, _ in }
        #expect(session.prefersEphemeralWebBrowserSession)
    }
}
