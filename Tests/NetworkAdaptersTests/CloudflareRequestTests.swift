import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Requests to Cloudflare and their answers", .serialized, .timeLimit(.minutes(1)))
struct CloudflareRequestTests {
    @Test("The key request follows no redirect and stops at 64 KiB [control:cf-jwks-bounds]")
    func keyRequestFollowsNoRedirectAndStopsAtItsLimit() async {
        let stub = StubWeb([
            "https://team.example/moved": .redirect(to: "https://other.example/keys"),
            "https://other.example/keys": .body(Data("{}".utf8)),
            "https://team.example/large": .bodyWithNoEnd(Data(count: 65537))
        ])
        var fetcher = URLSessionCloudflareJWKSFetcher(timeoutSeconds: 1)
        fetcher.loader.configure = stub.install
        await #expect(throws: NetworkAdapterError.cloudflareJWKSUnavailable(
            "Cloudflare JWKS returned a non-200 status"
        )) {
            _ = try await fetcher.fetchJWKS(from: #require(URL(string: "https://team.example/moved")))
        }
        #expect(stub.requests == ["https://team.example/moved"])
        await #expect(throws: NetworkAdapterError.cloudflareJWKSUnavailable(
            "Cloudflare JWKS payload exceeds size limit"
        )) {
            _ = try await fetcher.fetchJWKS(from: #require(URL(string: "https://team.example/large")))
        }
    }

    #if os(macOS)
        @Test("The Cloudflare API request follows no redirect and stops at 1 MiB [control:cf-api-bounds]")
        func apiRequestFollowsNoRedirectAndStopsAtItsLimit() async throws {
            let zones = "https://api.cloudflare.com/client/v4/zones/"
            let answer = #"{"success":true,"result":{"name":"example.com"}}"#
            let stub = StubWeb([
                zones + "moved": .redirect(to: "https://other.example/zone"),
                "https://other.example/zone": .body(Data(answer.utf8)),
                zones + "large": .body(Data(answer.utf8) + Data(repeating: 0x20, count: 1024 * 1024)),
                zones + "good": .body(Data(answer.utf8))
            ])
            var client = URLSessionCloudflareAPIClient()
            client.loader.configure = stub.install
            #expect(try await client.resolveZoneName(zoneID: "good", apiToken: "token") == "example.com")
            for zone in ["moved", "large"] {
                await #expect(throws: NetworkAdapterError.self) {
                    _ = try await client.resolveZoneName(zoneID: zone, apiToken: "token")
                }
            }
            #expect(!stub.requests.contains("https://other.example/zone"))
        }

        @Test("The cloudflared download follows only an HTTPS redirect [control:cfd-download-redirect]")
        func downloadFollowsOnlyAnHTTPSRedirect() async throws {
            let stub = StubWeb([
                "https://github.example/archive": .redirect(to: "https://assets.example/archive"),
                "https://assets.example/archive": .body(Data("archive".utf8)),
                "https://github.example/plain": .redirect(to: "http://assets.example/plain"),
                "http://assets.example/plain": .body(Data("archive".utf8))
            ])
            var downloader = URLSessionCloudflaredArchiveDownloader()
            downloader.loader.configure = stub.install
            let good = try #require(URL(string: "https://github.example/archive"))
            #expect(try await downloader.downloadArchive(from: good) == Data("archive".utf8))
            await #expect(throws: NetworkAdapterError.cloudflaredUnavailable(
                "cloudflared download returned a non-200 status"
            )) {
                _ = try await downloader.downloadArchive(from: #require(URL(string: "https://github.example/plain")))
            }
            #expect(!stub.requests.contains("http://assets.example/plain"))
        }
    #endif

    @Test("A team domain that is no plain host name is refused [control:cf-team-domain]", arguments: [
        "team.cloudflareaccess.com?x=1", "team.cloudflareaccess.com#f", "user:pw@team.cloudflareaccess.com",
        "team.cloudflareaccess.com:8443", "team.cloudflareaccess.com/path", "http://team.cloudflareaccess.com",
        "localhost"
    ])
    func teamDomainThatIsNoHostNameIsRefused(domain: String) {
        let refusal = NetworkAdapterError.cloudflareJWKSUnavailable("invalid Cloudflare Access team domain")
        #expect(throws: refusal) {
            _ = try CloudflareAccessJWKSValidator(
                policy: CloudflareAccessPolicy(teamDomain: domain, requiredAudience: "aud")
            )
        }
    }

    @Test("Two tokens under names that differ only in case give no token [control:cf-duplicate-headers]")
    func duplicateHeaderNamesGiveNoToken() {
        let twoTokens = ["Cf-Access-Jwt-Assertion": "a.b.c", "cf-access-jwt-assertion": "d.e.f"]
        #expect(CloudflareAccessJWKSValidator.extractJWT(fromHeaders: twoTokens) == nil)
        let twoCookies = ["Cookie": "CF_Authorization=a.b.c", "cookie": "CF_Authorization=d.e.f"]
        #expect(CloudflareAccessJWKSValidator.extractJWT(fromHeaders: twoCookies) == nil)
        let otherNames = ["Cf-Access-Jwt-Assertion": "a.b.c", "Accept": "x", "accept": "y"]
        #expect(CloudflareAccessJWKSValidator.extractJWT(fromHeaders: otherNames) == "a.b.c")
    }

    @Test("Zero bytes do not make a short RSA key long enough [control:cf-rsa-length]", arguments: [
        (bits: 1024, zeroBytes: 128, isAccepted: false),
        (bits: 2048, zeroBytes: 1, isAccepted: true)
    ])
    func zeroBytesDoNotMakeAShortKeyLongEnough(bits: Int, zeroBytes: Int, isAccepted: Bool) async throws {
        let fixture = try await makeRS256Fixture(kid: "rsa", bits: bits, zeroBytes: zeroBytes)
        let validator = try CloudflareAccessJWKSValidator(
            policy: CloudflareAccessPolicy(teamDomain: "team.cloudflareaccess.com", requiredAudience: "aud"),
            fetcher: FixedKeyFetcher(keys: JSONSerialization.data(withJSONObject: ["keys": [fixture.jwk]])),
            clock: { 1_800_000_000 }
        )
        let token = try fixture.signJWT([
            "iss": "https://team.cloudflareaccess.com",
            "aud": ["aud"],
            "exp": 1_800_000_900
        ])
        if isAccepted {
            #expect(try await validator.validate(jwt: token).issuer == "https://team.cloudflareaccess.com")
        } else {
            await #expect(throws: NetworkAdapterError.cloudflareAccessUnauthorized(
                "RSA JWK key size below minimum"
            )) {
                _ = try await validator.validate(jwt: token)
            }
        }
    }
}

private struct FixedKeyFetcher: CloudflareJWKSFetcher {
    let keys: Data

    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        keys
    }
}

private struct StubWeb: Sendable {
    init(_ answers: [String: StubURLProtocol.Answer]) {
        StubURLProtocol.state.withLock { $0 = StubURLProtocol.State(answers: answers) }
    }

    var requests: [String] {
        StubURLProtocol.state.withLock { $0.requests }
    }

    var install: @Sendable (URLSessionConfiguration) -> Void {
        { $0.protocolClasses = [StubURLProtocol.self] }
    }
}

private final class StubURLProtocol: URLProtocol {
    enum Answer: Sendable {
        case redirect(to: String)
        case body(Data)
        case bodyWithNoEnd(Data)
    }

    struct State: Sendable {
        var answers: [String: Answer] = [:]
        var requests: [String] = []
    }

    static let state = Mutex(State())

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let answer = Self.state.withLock({ state in
            state.requests.append(url.absoluteString)
            return state.answers[url.absoluteString]
        }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        switch answer {
        case let .redirect(target):
            guard let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil),
                  let targetURL = URL(string: target)
            else {
                return
            }
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: targetURL), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case let .body(data):
            send(data, for: url)
            client?.urlProtocolDidFinishLoading(self)
        case let .bodyWithNoEnd(data):
            send(data, for: url)
        }
    }

    override func stopLoading() {}

    private func send(_ data: Data, for url: URL) {
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: data)
    }
}
