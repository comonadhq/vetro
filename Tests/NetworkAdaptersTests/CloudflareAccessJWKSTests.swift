import CryptoKit
import CryptoNoise
import Foundation
import Security
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Cloudflare Access JWKS and WebSocket Codec", .timeLimit(.minutes(1)))
struct CloudflareAccessJWKSTests {
    @Test(
        "RS256 and ES256 Cloudflare Access JWTs validate, also with a zero byte before the key"
    )
    func rs256AndEs256ValidateAgainstJWKS() async throws {
        let rsaFixture = try await makeRS256Fixture(kid: "rsa-key-1", bits: 2048, zeroBytes: 1)
        let ecFixture = try makeES256Fixture(kid: "ec-key-1")
        let jwksPayload = try encodeJWKS([rsaFixture.jwk, ecFixture.jwk])
        let fetcher = StubJWKSFetcher(responses: [.success(jwksPayload)])

        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-123",
            allowedEmails: ["alex@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(
            policy: policy,
            fetcher: fetcher,
            clock: { 1_800_000_000 }
        )

        let rsaJWT = try rsaFixture.signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["aud-vetro-123"],
            "exp": 1_800_000_600,
            "nbf": 1_799_999_900,
            "email": "Alex@Comonad.co.uk"
        ])
        let rsaClaims = try await validator.validate(headers: ["Cf-Access-Jwt-Assertion": rsaJWT])
        #expect(rsaClaims.issuer == "https://comonad.cloudflareaccess.com")
        #expect(rsaClaims.audiences == ["aud-vetro-123"])
        #expect(rsaClaims.email?.lowercased() == "alex@comonad.co.uk")

        let ecJWT = try ecFixture.signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": "aud-vetro-123",
            "exp": 1_800_000_600,
            "email": "alex@comonad.co.uk"
        ])
        let ecClaims = try await validator.validate(headers: ["Cookie": "foo=1; CF_Authorization=\(ecJWT)"])
        #expect(ecClaims.audiences == ["aud-vetro-123"])
        #expect(fetcher.fetchCount == 1)
    }

    @Test("JWKS validator rejects alg none, HS256, tampered signatures, wrong email, and expired tokens")
    func jwksRejectionsEnforceSecurityPolicy() async throws {
        let firstKey = try makeES256Fixture(kid: "key-v1")
        let fetcher = try StubJWKSFetcher(responses: [.success(encodeJWKS([firstKey.jwk]))])
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-123",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(policy: policy, fetcher: fetcher, clock: { 1_800_000_000 })
        let validV1 = try firstKey.signJWT(makeClaims(email: "owner@comonad.co.uk", exp: 1_800_000_500))
        _ = try await validator.validate(jwt: validV1)

        var tamperedParts = validV1.split(separator: ".").map(String.init)
        tamperedParts[2] = NoiseEncoding.encodeBase64URL(Data(repeating: 0xAB, count: 64))
        await expectValidatorError(
            validator,
            jwt: tamperedParts.joined(separator: "."),
            expected: .cloudflareAccessUnauthorized("invalid ES256 JWT signature")
        )

        let algNone = NoiseEncoding.encodeBase64URL(Data(#"{"alg":"none","kid":"key-v1"}"#.utf8))
        let hs256 = NoiseEncoding.encodeBase64URL(Data(#"{"alg":"HS256","kid":"key-v1"}"#.utf8))
        await expectValidatorError(
            validator,
            jwt: "\(algNone).\(tamperedParts[1]).",
            expected: .cloudflareAccessUnauthorized("unsupported JWT algorithm or missing kid")
        )
        await expectValidatorError(
            validator,
            jwt: "\(hs256).\(tamperedParts[1]).\(tamperedParts[2])",
            expected: .cloudflareAccessUnauthorized("unsupported JWT algorithm or missing kid")
        )

        let wrongEmailJWT = try firstKey.signJWT(makeClaims(email: "intruder@example.com", exp: 1_800_000_500))
        await expectValidatorError(
            validator,
            jwt: wrongEmailJWT,
            expected: .cloudflareAccessForbidden("Cloudflare Access JWT email not allowed")
        )

        let expiredJWT = try firstKey.signJWT(makeClaims(email: "owner@comonad.co.uk", exp: 1_799_999_000))
        await expectValidatorError(
            validator,
            jwt: expiredJWT,
            expected: .cloudflareAccessUnauthorized("Cloudflare Access JWT expired")
        )
    }

    private func makeClaims(email: String, exp: Int64) -> [String: Any] {
        [
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["aud-vetro-123"],
            "exp": exp,
            "email": email
        ]
    }

    @Test("JWKS validator refreshes keys after rate limit interval on unknown kid rotation")
    func jwksRefreshesOnKidRotation() async throws {
        let firstKey = try makeES256Fixture(kid: "key-v1")
        let rotatedKey = try makeES256Fixture(kid: "key-v2")
        let nowBox = Mutex<Int64>(1_800_000_000)
        let firstJWKS = try encodeJWKS([firstKey.jwk])
        let rotatedJWKS = try encodeJWKS([rotatedKey.jwk])
        let fetcher = StubJWKSFetcher(responses: [.success(firstJWKS), .success(rotatedJWKS)])
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-123",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(
            policy: policy,
            fetcher: fetcher,
            clock: { nowBox.withLock { $0 } },
            minRefreshIntervalSeconds: 10
        )
        let validV1 = try firstKey.signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["aud-vetro-123"],
            "exp": 1_800_000_500,
            "email": "owner@comonad.co.uk"
        ])
        _ = try await validator.validate(jwt: validV1)

        nowBox.withLock { $0 += 15 }
        let rotatedJWT = try rotatedKey.signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["aud-vetro-123"],
            "exp": 1_800_000_500,
            "email": "owner@comonad.co.uk"
        ])
        let claims = try await validator.validate(jwt: rotatedJWT)
        #expect(claims.email == "owner@comonad.co.uk")
        #expect(fetcher.fetchCount == 2)
    }

    @Test("JWKS validator coalesces concurrent cache misses and throttles retries after fetch failure")
    func jwksCoalescesConcurrentMissesAndThrottlesFailedRetries() async throws {
        let key = try makeES256Fixture(kid: "key-coalesce")
        let jwks = try encodeJWKS([key.jwk])
        let nowBox = Mutex<Int64>(1_800_000_000)
        let delayedFetcher = DelayedRefetchJWKSFetcher(responses: [
            .failure(.cloudflareJWKSUnavailable("upstream 503")),
            .success(jwks)
        ])
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-123",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(
            policy: policy,
            fetcher: delayedFetcher,
            clock: { nowBox.withLock { $0 } },
            minRefreshIntervalSeconds: 15
        )
        let jwt = try key.signJWT(makeClaims(email: "owner@comonad.co.uk", exp: 1_800_000_500))

        await expectValidatorError(
            validator,
            jwt: jwt,
            expected: .cloudflareJWKSUnavailable("upstream 503")
        )
        #expect(delayedFetcher.fetchCount == 1)

        nowBox.withLock { $0 += 5 }
        await expectValidatorError(
            validator,
            jwt: jwt,
            expected: .cloudflareJWKSUnavailable("upstream 503")
        )
        #expect(delayedFetcher.fetchCount == 1)

        nowBox.withLock { $0 += 15 }
        let results = try await withThrowingTaskGroup(of: CloudflareAccessClaims.self) { group in
            for _ in 0 ..< 5 {
                group.addTask {
                    try await validator.validate(jwt: jwt)
                }
            }
            var collected: [CloudflareAccessClaims] = []
            for try await claims in group {
                collected.append(claims)
            }
            return collected
        }
        #expect(results.count == 5)
        #expect(delayedFetcher.fetchCount == 2)
    }

    @Test("Waiter joining a failed JWKS refresh never accepts an expired cached key")
    func waiterJoiningFailedRefreshRejectsExpiredCachedKey() async throws {
        let key = try makeES256Fixture(kid: "key-expiring")
        let jwks = try encodeJWKS([key.jwk])
        let nowBox = Mutex<Int64>(1_800_000_000)
        let fetcher = DelayedRefetchJWKSFetcher(responses: [
            .success(jwks),
            .failure(.cloudflareJWKSUnavailable("jwks outage"))
        ])
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-123",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(
            policy: policy,
            fetcher: fetcher,
            clock: { nowBox.withLock { $0 } },
            cacheTTLSeconds: 60,
            minRefreshIntervalSeconds: 10
        )
        let jwt = try key.signJWT(makeClaims(email: "owner@comonad.co.uk", exp: 1_800_000_900))
        _ = try await validator.validate(jwt: jwt)

        nowBox.withLock { $0 += 120 }
        let failures = await withTaskGroup(of: NetworkAdapterError?.self) { group in
            for _ in 0 ..< 3 {
                group.addTask {
                    do throws(NetworkAdapterError) {
                        _ = try await validator.validate(jwt: jwt)
                        return nil
                    } catch {
                        return error
                    }
                }
            }
            var collected: [NetworkAdapterError?] = []
            for await err in group {
                collected.append(err)
            }
            return collected
        }
        #expect(failures.count == 3)
        #expect(failures.allSatisfy { $0 == NetworkAdapterError.cloudflareJWKSUnavailable("jwks outage") })
        #expect(fetcher.fetchCount == 2)
    }

    private func expectValidatorError(
        _ validator: CloudflareAccessJWKSValidator,
        jwt: String,
        expected: NetworkAdapterError
    ) async {
        do {
            _ = try await validator.validate(jwt: jwt)
            Issue.record("Expected error \(expected), but validation succeeded")
        } catch {
            #expect(error == expected)
        }
    }

    @Test("WebSocket HTTP Upgrade parser and RFC 6455 masked/unmasked frame codec enforce bounds")
    func webSocketUpgradeAndFrameCodec() throws {
        let rawUpgrade = [
            "GET /v1/ws/control?ignored=1 HTTP/1.1",
            "Host: 127.0.0.1:41779",
            "Upgrade: websocket",
            "Connection: keep-alive, Upgrade",
            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
            "Sec-WebSocket-Version: 13",
            "Cf-Access-Jwt-Assertion: token-abc",
            "",
            ""
        ].joined(separator: "\r\n")
        let req = try WebSocketHTTPCodec.parseUpgradeRequest(Data(rawUpgrade.utf8))
        #expect(req.path == "/v1/ws/control")
        #expect(req.headers["cf-access-jwt-assertion"] == "token-abc")
        let acceptBytes = WebSocketHTTPCodec.acceptResponse(forKey: "dGhlIHNhbXBsZSBub25jZQ==")
        let accept = String(data: acceptBytes, encoding: .utf8) ?? ""
        #expect(accept.contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))

        let payload = Data(repeating: 0x5A, count: 300)
        var maskedWire = try WebSocketFrameCodec.encodeFrame(
            opcode: .binary,
            payload: payload,
            maskKey: [0x11, 0x22, 0x33, 0x44]
        )
        let decoded = try WebSocketFrameCodec.decodeNextFrame(from: &maskedWire, requireMasked: true)
        #expect(decoded == WebSocketFrame(fin: true, opcode: .binary, payload: payload))
        #expect(maskedWire.isEmpty)

        var unmaskedWire = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: Data([1, 2, 3]))
        #expect(throws: NetworkAdapterError.invalidHandshakeHeader) {
            _ = try WebSocketFrameCodec.decodeNextFrame(from: &unmaskedWire, requireMasked: true)
        }

        let badKeyUpgrade = [
            "GET /v1/ws/control HTTP/1.1",
            "Host: 127.0.0.1:41779",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: not-a-16-byte-key",
            "Sec-WebSocket-Version: 13",
            "",
            ""
        ].joined(separator: "\r\n")
        #expect(throws: NetworkAdapterError.invalidHandshakeHeader) {
            _ = try WebSocketHTTPCodec.parseUpgradeRequest(Data(badKeyUpgrade.utf8))
        }

        var nonMinimal16 = Data([0x82, 0x7E, 0x00, 0x05, 1, 2, 3, 4, 5])
        #expect(throws: NetworkAdapterError.invalidHandshakeHeader) {
            _ = try WebSocketFrameCodec.decodeNextFrame(from: &nonMinimal16, requireMasked: false)
        }

        var nonMinimal64 = Data([0x82, 0x7F, 0, 0, 0, 0, 0, 0, 0x01, 0x00]) + Data(repeating: 0xAA, count: 256)
        #expect(throws: NetworkAdapterError.invalidHandshakeHeader) {
            _ = try WebSocketFrameCodec.decodeNextFrame(from: &nonMinimal64, requireMasked: false)
        }
    }
}

private final class StubJWKSFetcher: CloudflareJWKSFetcher {
    private let state: Mutex<(index: Int, responses: [Result<Data, NetworkAdapterError>])>

    init(responses: [Result<Data, NetworkAdapterError>]) {
        state = Mutex((0, responses))
    }

    var fetchCount: Int {
        state.withLock { $0.index }
    }

    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        let result: Result<Data, NetworkAdapterError> = state.withLock { current in
            let idx = min(current.index, max(0, current.responses.count - 1))
            current.index += 1
            return current.responses[idx]
        }
        return try result.get()
    }
}

private final class DelayedRefetchJWKSFetcher: CloudflareJWKSFetcher {
    private let state: Mutex<(index: Int, responses: [Result<Data, NetworkAdapterError>])>

    init(responses: [Result<Data, NetworkAdapterError>]) {
        state = Mutex((0, responses))
    }

    var fetchCount: Int {
        state.withLock { $0.index }
    }

    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        let (fetchIndex, result) = state.withLock { current -> (Int, Result<Data, NetworkAdapterError>) in
            let fetchIndex = current.index
            current.index += 1
            return (fetchIndex, current.responses[min(fetchIndex, max(0, current.responses.count - 1))])
        }
        if fetchIndex > 0 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return try result.get()
    }
}

struct SignedJWKFixture {
    let jwk: [String: String]
    let signJWT: ([String: Any]) throws -> String
}

private func encodeJWKS(_ keys: [[String: String]]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["keys": keys])
}

private func makeES256Fixture(kid: String) throws -> SignedJWKFixture {
    let privateKey = P256.Signing.PrivateKey()
    let rawPub = privateKey.publicKey.rawRepresentation
    let jwk: [String: String] = [
        "kid": kid,
        "kty": "EC",
        "crv": "P-256",
        "alg": "ES256",
        "x": NoiseEncoding.encodeBase64URL(Data(rawPub.prefix(32))),
        "y": NoiseEncoding.encodeBase64URL(Data(rawPub.suffix(32)))
    ]
    return SignedJWKFixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let signingInput = "\(NoiseEncoding.encodeBase64URL(headerData)).\(NoiseEncoding.encodeBase64URL(payloadData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}

func makeRS256Fixture(kid: String, bits: Int, zeroBytes: Int) async throws -> SignedJWKFixture {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            do {
                let attributes: [String: Any] = [
                    kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                    kSecAttrKeySizeInBits as String: bits
                ]
                var keyError: Unmanaged<CFError>?
                guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError),
                      let publicKey = SecKeyCopyPublicKey(privateKey),
                      let externalPub = SecKeyCopyExternalRepresentation(publicKey, &keyError) as Data?
                else {
                    throw NetworkAdapterError.identityGenerationFailed("RSA key generation failed")
                }
                let (modulus, exponent) = try parsePKCS1RSAPublicKey(externalPub)
                let jwk: [String: String] = [
                    "kid": kid,
                    "kty": "RSA",
                    "alg": "RS256",
                    "n": NoiseEncoding.encodeBase64URL(Data(count: zeroBytes) + modulus),
                    "e": NoiseEncoding.encodeBase64URL(exponent)
                ]
                let fixture = SignedJWKFixture(jwk: jwk) { claims in
                    let headerData = try JSONSerialization.data(
                        withJSONObject: ["alg": "RS256", "kid": kid, "typ": "JWT"]
                    )
                    let payloadData = try JSONSerialization.data(withJSONObject: claims)
                    let encodedHeader = NoiseEncoding.encodeBase64URL(headerData)
                    let encodedPayload = NoiseEncoding.encodeBase64URL(payloadData)
                    let signingInput = "\(encodedHeader).\(encodedPayload)"
                    var signErr: Unmanaged<CFError>?
                    guard let sig = SecKeyCreateSignature(
                        privateKey,
                        .rsaSignatureMessagePKCS1v15SHA256,
                        Data(signingInput.utf8) as CFData,
                        &signErr
                    ) as Data? else {
                        throw NetworkAdapterError.identityGenerationFailed("RSA sign failed")
                    }
                    return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
                }
                continuation.resume(returning: fixture)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

private func parsePKCS1RSAPublicKey(_ der: Data) throws -> (Data, Data) {
    var offset = der.startIndex
    func readLength() throws -> Int {
        guard offset < der.endIndex else {
            throw NetworkAdapterError.invalidHandshakeHeader
        }
        let first = Int(der[offset])
        offset = der.index(after: offset)
        if (first & 0x80) == 0 {
            return first
        }
        let count = first & 0x7F
        var length = 0
        for _ in 0 ..< count {
            length = (length << 8) | Int(der[offset])
            offset = der.index(after: offset)
        }
        return length
    }
    guard der[offset] == 0x30 else {
        throw NetworkAdapterError.invalidHandshakeHeader
    }
    offset = der.index(after: offset)
    _ = try readLength()

    func readInteger() throws -> Data {
        guard der[offset] == 0x02 else {
            throw NetworkAdapterError.invalidHandshakeHeader
        }
        offset = der.index(after: offset)
        let len = try readLength()
        let end = der.index(offset, offsetBy: len)
        var bytes = Data(der[offset ..< end])
        offset = end
        if bytes.first == 0x00, bytes.count > 1 {
            bytes.removeFirst()
        }
        return bytes
    }
    return try (readInteger(), readInteger())
}
