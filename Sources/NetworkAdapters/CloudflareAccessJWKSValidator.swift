import CryptoKit
import CryptoNoise
import Foundation
import Security
import TransportCore

public enum CloudflareTunnelAuth: Equatable, Sendable {
    case none
    case serviceToken(clientID: String, clientSecret: String)
    case accessJWT(String)

    public var httpHeaders: [String: String] {
        switch self {
        case .none:
            [:]
        case let .serviceToken(clientID, clientSecret):
            [
                "CF-Access-Client-Id": clientID,
                "CF-Access-Client-Secret": clientSecret
            ]
        case let .accessJWT(jwt):
            [
                "Cf-Access-Jwt-Assertion": jwt,
                "Cookie": "CF_Authorization=\(jwt)"
            ]
        }
    }
}

public protocol CloudflareJWKSFetcher: Sendable {
    func fetchJWKS(from url: URL) async throws(NetworkAdapterError) -> Data
}

public struct URLSessionCloudflareJWKSFetcher: CloudflareJWKSFetcher {
    public static let maxResponseBytes = 64 * 1024

    var loader: BoundedHTTPSLoader

    public init(timeoutSeconds: TimeInterval = 5.0) {
        loader = BoundedHTTPSLoader(
            redirects: .refuse,
            maxBytes: Self.maxResponseBytes,
            idleSeconds: max(1.0, timeoutSeconds),
            totalSeconds: 10
        )
    }

    public func fetchJWKS(from url: URL) async throws(NetworkAdapterError) -> Data {
        guard url.scheme?.lowercased() == "https" else {
            throw .cloudflareJWKSUnavailable("JWKS URL must use HTTPS")
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await loader.data(for: URLRequest(url: url))
        } catch BoundedHTTPSLoader.LoadError.tooLarge {
            throw .cloudflareJWKSUnavailable("Cloudflare JWKS payload exceeds size limit")
        } catch {
            throw .cloudflareJWKSUnavailable("failed to fetch Cloudflare JWKS: \(error.localizedDescription)")
        }
        guard response.statusCode == 200 else {
            throw .cloudflareJWKSUnavailable("Cloudflare JWKS returned a non-200 status")
        }
        return data
    }
}

public actor CloudflareAccessJWKSValidator {
    public typealias Clock = @Sendable () -> Int64

    public static let maxJWTBytes = 16 * 1024

    public let policy: CloudflareAccessPolicy
    public let jwksURL: URL

    private let fetcher: any CloudflareJWKSFetcher
    private let clock: Clock
    private let cacheTTLSeconds: Int64
    private let minRefreshIntervalSeconds: Int64

    private var cachedKeysByKID: [String: CloudflareJWK] = [:]
    private var lastFetchUnixSeconds: Int64?
    private var lastRefreshAttemptUnixSeconds: Int64?
    private var lastRefreshError: NetworkAdapterError?
    private var inFlightRefreshTask: Task<Result<Void, NetworkAdapterError>, Never>?

    public init(
        policy: CloudflareAccessPolicy,
        fetcher: any CloudflareJWKSFetcher = URLSessionCloudflareJWKSFetcher(),
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        cacheTTLSeconds: Int64 = 900,
        minRefreshIntervalSeconds: Int64 = 30
    ) throws(NetworkAdapterError) {
        let teamHost = String(policy.expectedIssuer.dropFirst("https://".count))
        guard CloudflareHostname(validating: teamHost)?.rawValue == teamHost,
              let url = URL(string: "\(policy.expectedIssuer)/cdn-cgi/access/certs")
        else {
            throw .cloudflareJWKSUnavailable("invalid Cloudflare Access team domain")
        }
        self.policy = policy
        jwksURL = url
        self.fetcher = fetcher
        self.clock = clock
        self.cacheTTLSeconds = max(60, cacheTTLSeconds)
        self.minRefreshIntervalSeconds = max(1, minRefreshIntervalSeconds)
    }

    public static func extractJWT(fromHeaders headers: [String: String]) -> String? {
        let assertions = headers.filter { $0.key.lowercased() == "cf-access-jwt-assertion" }
        let cookies = headers.filter { $0.key.lowercased() == "cookie" }
        guard assertions.count <= 1, cookies.count <= 1 else {
            return nil
        }
        if let assertion = assertions.first?.value.trimmingCharacters(in: .whitespacesAndNewlines),
           !assertion.isEmpty {
            return assertion
        }
        guard let cookieHeader = cookies.first?.value else {
            return nil
        }
        for rawPair in cookieHeader.split(separator: ";") {
            let pair = rawPair.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, parts[0] == "CF_Authorization" {
                let value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    public func validate(headers: [String: String]) async throws(NetworkAdapterError) -> CloudflareAccessClaims {
        guard let jwt = Self.extractJWT(fromHeaders: headers) else {
            throw .cloudflareAccessUnauthorized("missing Cf-Access-Jwt-Assertion header")
        }
        return try await validate(jwt: jwt)
    }

    public func validate(jwt: String) async throws(NetworkAdapterError) -> CloudflareAccessClaims {
        let trimmed = jwt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= Self.maxJWTBytes else {
            throw .cloudflareAccessUnauthorized("invalid Cloudflare Access JWT size")
        }
        let parsed = try CloudflareJWSParser.parse(trimmed)
        let key = try await resolveKey(kid: parsed.header.kid)
        try CloudflareJWSVerifier.verifySignature(parsed, with: key)
        do throws(AccessPolicyError) {
            try policy.validate(claims: parsed.claims, nowUnixSeconds: clock())
        } catch {
            throw mapPolicyError(error)
        }
        return parsed.claims
    }

    private func resolveKey(kid: String) async throws(NetworkAdapterError) -> CloudflareJWK {
        let now = clock()
        let isCacheFresh = lastFetchUnixSeconds.map { now - $0 < cacheTTLSeconds } ?? false
        if isCacheFresh, let cached = cachedKeysByKID[kid] {
            return cached
        }
        if let activeRefresh = inFlightRefreshTask {
            let outcome = await activeRefresh.value
            try outcome.get()
            guard let key = cachedKeysByKID[kid] else {
                throw .cloudflareAccessUnauthorized("unknown Cloudflare Access signing key id")
            }
            return key
        }
        let canAttemptRefresh = lastRefreshAttemptUnixSeconds.map { now - $0 >= minRefreshIntervalSeconds } ?? true
        if canAttemptRefresh {
            try await runSharedRefresh(nowUnixSeconds: now)
        } else if !isCacheFresh, let lastRefreshError {
            throw lastRefreshError
        }
        guard let key = cachedKeysByKID[kid] else {
            throw .cloudflareAccessUnauthorized("unknown Cloudflare Access signing key id")
        }
        return key
    }

    private func runSharedRefresh(nowUnixSeconds: Int64) async throws(NetworkAdapterError) {
        lastRefreshAttemptUnixSeconds = nowUnixSeconds
        let fetcher = fetcher
        let url = jwksURL
        let task = Task<Result<Void, NetworkAdapterError>, Never> {
            do throws(NetworkAdapterError) {
                let raw = try await fetcher.fetchJWKS(from: url)
                let keysByID = try Self.decodeJWKSKeys(from: raw)
                self.applySuccessfulRefresh(keysByID: keysByID, fetchedAtUnixSeconds: nowUnixSeconds)
                return .success(())
            } catch {
                self.applyFailedRefresh(error: error)
                return .failure(error)
            }
        }
        inFlightRefreshTask = task
        let outcome = await task.value
        if inFlightRefreshTask == task {
            inFlightRefreshTask = nil
        }
        try outcome.get()
    }

    private func applySuccessfulRefresh(keysByID: [String: CloudflareJWK], fetchedAtUnixSeconds: Int64) {
        cachedKeysByKID = keysByID
        lastFetchUnixSeconds = fetchedAtUnixSeconds
        lastRefreshError = nil
    }

    private func applyFailedRefresh(error: NetworkAdapterError) {
        lastRefreshError = error
    }

    private static func decodeJWKSKeys(from raw: Data) throws(NetworkAdapterError) -> [String: CloudflareJWK] {
        let decoded: CloudflareJWKSResponse
        do {
            decoded = try JSONDecoder().decode(CloudflareJWKSResponse.self, from: raw)
        } catch {
            throw .cloudflareJWKSUnavailable("malformed Cloudflare JWKS response")
        }
        var keysByID: [String: CloudflareJWK] = [:]
        for key in decoded.keys where !key.kid.isEmpty {
            keysByID[key.kid] = key
        }
        guard !keysByID.isEmpty else {
            throw .cloudflareJWKSUnavailable("Cloudflare JWKS contained no usable keys")
        }
        return keysByID
    }

    private func mapPolicyError(_ error: AccessPolicyError) -> NetworkAdapterError {
        switch error {
        case .tokenExpired:
            .cloudflareAccessUnauthorized("Cloudflare Access JWT expired")
        case .tokenNotYetValid:
            .cloudflareAccessUnauthorized("Cloudflare Access JWT not yet valid")
        case .issuerMismatch:
            .cloudflareAccessForbidden("Cloudflare Access JWT issuer mismatch")
        case .audienceMismatch:
            .cloudflareAccessForbidden("Cloudflare Access JWT audience mismatch")
        case .missingEmailClaim:
            .cloudflareAccessForbidden("Cloudflare Access JWT missing email claim")
        case .emailNotAllowed:
            .cloudflareAccessForbidden("Cloudflare Access JWT email not allowed")
        case .tailscalePeerOffline, .tailscalePeerDenied, .quickTunnelDisabled, .quickTunnelExpired:
            .cloudflareAccessForbidden("Cloudflare Access policy denied")
        }
    }
}

struct CloudflareJWKSResponse: Decodable, Sendable {
    let keys: [CloudflareJWK]
}

struct CloudflareJWK: Decodable, Sendable {
    let kid: String
    let kty: String
    let alg: String?
    let n: String?
    let e: String?
    let crv: String?
    let x: String?
    let y: String?
}

struct ParsedCloudflareJWS: Sendable {
    struct Header: Decodable, Sendable {
        let alg: String
        let kid: String
    }

    let header: Header
    let claims: CloudflareAccessClaims
    let signingInput: Data
    let signature: Data
}

enum CloudflareJWSParser {
    private struct PayloadDTO: Decodable {
        let iss: String
        let aud: AudienceValue
        let exp: Int64
        let nbf: Int64?
        let email: String?
    }

    private enum AudienceValue: Decodable {
        case single(String)
        case multiple([String])

        var values: [String] {
            switch self {
            case let .single(value):
                [value]
            case let .multiple(values):
                values
            }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let single = try? container.decode(String.self) {
                self = .single(single)
            } else {
                self = try .multiple(container.decode([String].self))
            }
        }
    }

    static func parse(_ jwt: String) throws(NetworkAdapterError) -> ParsedCloudflareJWS {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else {
            throw .cloudflareAccessUnauthorized("malformed JWT structure")
        }
        let headerPart = String(segments[0])
        let payloadPart = String(segments[1])
        let signaturePart = String(segments[2])

        let headerData = try decodeBase64URL(headerPart)
        let header: ParsedCloudflareJWS.Header
        do {
            header = try JSONDecoder().decode(ParsedCloudflareJWS.Header.self, from: headerData)
        } catch {
            throw .cloudflareAccessUnauthorized("malformed JWT header or claims")
        }
        guard header.alg == "RS256" || header.alg == "ES256", !header.kid.isEmpty else {
            throw .cloudflareAccessUnauthorized("unsupported JWT algorithm or missing kid")
        }
        let payloadData = try decodeBase64URL(payloadPart)
        let signatureData = try decodeBase64URL(signaturePart)

        let payload: PayloadDTO
        do {
            payload = try JSONDecoder().decode(PayloadDTO.self, from: payloadData)
        } catch {
            throw .cloudflareAccessUnauthorized("malformed JWT header or claims")
        }
        let signingInput = Data("\(headerPart).\(payloadPart)".utf8)
        let claims = CloudflareAccessClaims(
            issuer: payload.iss,
            audiences: payload.aud.values,
            expiresAtUnixSeconds: payload.exp,
            notBeforeUnixSeconds: payload.nbf,
            email: payload.email
        )
        return ParsedCloudflareJWS(
            header: header,
            claims: claims,
            signingInput: signingInput,
            signature: signatureData
        )
    }

    static func decodeBase64URL(_ encoded: String) throws(NetworkAdapterError) -> Data {
        do {
            return try NoiseEncoding.decodeBase64URL(encoded)
        } catch {
            throw .cloudflareAccessUnauthorized("invalid base64url segment in JWT or JWKS")
        }
    }
}

enum CloudflareJWSVerifier {
    static func verifySignature(_ jws: ParsedCloudflareJWS, with jwk: CloudflareJWK) throws(NetworkAdapterError) {
        if let keyAlg = jwk.alg, keyAlg != jws.header.alg {
            throw .cloudflareAccessUnauthorized("JWK algorithm does not match JWT header")
        }
        switch jws.header.alg {
        case "RS256":
            try verifyRS256(jws, with: jwk)
        case "ES256":
            try verifyES256(jws, with: jwk)
        default:
            throw .cloudflareAccessUnauthorized("unsupported JWT algorithm")
        }
    }

    private static func verifyRS256(_ jws: ParsedCloudflareJWS, with jwk: CloudflareJWK) throws(NetworkAdapterError) {
        guard jwk.kty == "RSA", let nRaw = jwk.n, let eRaw = jwk.e else {
            throw .cloudflareAccessUnauthorized("invalid RSA JWK parameters")
        }
        let modulus = try CloudflareJWSParser.decodeBase64URL(nRaw)
        let exponent = try CloudflareJWSParser.decodeBase64URL(eRaw)
        guard modulus.drop(while: { $0 == 0 }).count >= 256, !exponent.isEmpty else {
            throw .cloudflareAccessUnauthorized("RSA JWK key size below minimum")
        }
        let derKey = buildPKCS1RSAPublicKeyDER(modulus: modulus, exponent: exponent)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        var cfError: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(derKey as CFData, attributes as CFDictionary, &cfError) else {
            throw .cloudflareAccessUnauthorized("failed to construct RSA public key from JWKS")
        }
        var verifyError: Unmanaged<CFError>?
        let valid = SecKeyVerifySignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            jws.signingInput as CFData,
            jws.signature as CFData,
            &verifyError
        )
        guard valid else {
            throw .cloudflareAccessUnauthorized("invalid RS256 JWT signature")
        }
    }

    private static func verifyES256(_ jws: ParsedCloudflareJWS, with jwk: CloudflareJWK) throws(NetworkAdapterError) {
        guard jwk.kty == "EC", jwk.crv == "P-256", let xRaw = jwk.x, let yRaw = jwk.y else {
            throw .cloudflareAccessUnauthorized("invalid EC P-256 JWK parameters")
        }
        let xBytes = try padCoordinate(CloudflareJWSParser.decodeBase64URL(xRaw))
        let yBytes = try padCoordinate(CloudflareJWSParser.decodeBase64URL(yRaw))
        var rawPub = Data(capacity: 64)
        rawPub.append(xBytes)
        rawPub.append(yBytes)
        let publicKey: P256.Signing.PublicKey
        let signature: P256.Signing.ECDSASignature
        do {
            publicKey = try P256.Signing.PublicKey(rawRepresentation: rawPub)
            signature = try P256.Signing.ECDSASignature(rawRepresentation: jws.signature)
        } catch {
            throw .cloudflareAccessUnauthorized("invalid ES256 key or signature format")
        }
        guard publicKey.isValidSignature(signature, for: jws.signingInput) else {
            throw .cloudflareAccessUnauthorized("invalid ES256 JWT signature")
        }
    }

    private static func padCoordinate(_ raw: Data) throws(NetworkAdapterError) -> Data {
        guard raw.count <= 32 else {
            throw .cloudflareAccessUnauthorized("EC coordinate exceeds 32 bytes")
        }
        if raw.count == 32 {
            return raw
        }
        var padded = Data(repeating: 0, count: 32 - raw.count)
        padded.append(raw)
        return padded
    }

    private static func buildPKCS1RSAPublicKeyDER(modulus: Data, exponent: Data) -> Data {
        let encodedModulus = encodeASN1Integer(modulus)
        let encodedExponent = encodeASN1Integer(exponent)
        var sequenceBody = Data(capacity: encodedModulus.count + encodedExponent.count)
        sequenceBody.append(encodedModulus)
        sequenceBody.append(encodedExponent)
        var result = Data([0x30])
        result.append(encodeASN1Length(sequenceBody.count))
        result.append(sequenceBody)
        return result
    }

    private static func encodeASN1Integer(_ raw: Data) -> Data {
        let trimmed = raw.drop { $0 == 0 }
        var bytes = trimmed.isEmpty ? Data([0x00]) : Data(trimmed)
        if let first = bytes.first, (first & 0x80) != 0 {
            bytes.insert(0x00, at: bytes.startIndex)
        }
        var encoded = Data([0x02])
        encoded.append(encodeASN1Length(bytes.count))
        encoded.append(bytes)
        return encoded
    }

    private static func encodeASN1Length(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var remaining = length
        var lengthBytes: [UInt8] = []
        while remaining > 0 {
            lengthBytes.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        var encoded = Data([0x80 | UInt8(lengthBytes.count)])
        encoded.append(contentsOf: lengthBytes)
        return encoded
    }
}
