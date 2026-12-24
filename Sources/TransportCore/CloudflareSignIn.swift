import CoreProtocol
import Foundation

public enum CloudflareAccessAppCheckResult: Equatable, Sendable {
    case unknown
    case canListAccessApps
    case manualDashboardSetupRequired(httpStatus: Int, apiCode: Int?)
}

public struct CloudflareManagedTunnelSummary: Equatable, Sendable {
    public let tunnelID: String
    public let tunnelName: String
    public let hostname: String
    public let zoneName: String?
    public let accessConfigured: Bool
    public let accessCapability: CloudflareAccessAppCheckResult

    public init(
        tunnelID: String,
        tunnelName: String,
        hostname: String,
        zoneName: String?,
        accessConfigured: Bool,
        accessCapability: CloudflareAccessAppCheckResult
    ) {
        self.tunnelID = tunnelID
        self.tunnelName = tunnelName
        self.hostname = hostname
        self.zoneName = zoneName
        self.accessConfigured = accessConfigured
        self.accessCapability = accessCapability
    }
}

public enum CloudflareSignInFailure: Error, Equatable, Sendable {
    case cloudflaredUnavailable
    case signInCancelled
    case signInTimedOut
    case certMissingOrInvalid
    case zoneResolutionFailed
    case tunnelCreateFailed
    case dnsRouteFailed
    case tunnelStartFailed
}

public enum CloudflareSignInState: Equatable, Sendable {
    case signedOut
    case awaitingBrowserSignIn(signInURL: URL?)
    case provisioningTunnel
    case running(CloudflareManagedTunnelSummary)
    case failed(CloudflareSignInFailure)
}

public enum CloudflareSetupAction: Equatable, Sendable {
    case signIn
    case openBrowser(URL)
    case cancel
    case retry
    case signOut

    public var title: String {
        switch self {
        case .signIn:
            "Sign in to Cloudflare"
        case .openBrowser:
            "Open Browser"
        case .cancel:
            "Cancel"
        case .retry:
            "Retry"
        case .signOut:
            "Sign Out…"
        }
    }
}

public struct CloudflareSetupStep: Equatable, Sendable {
    public let line: String
    public let primaryAction: CloudflareSetupAction?
    public let secondaryAction: CloudflareSetupAction?
    public let showsProgress: Bool

    public init(
        line: String,
        primaryAction: CloudflareSetupAction?,
        secondaryAction: CloudflareSetupAction?,
        showsProgress: Bool
    ) {
        self.line = line
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.showsProgress = showsProgress
    }
}

public func cloudflareSetupStep(for state: CloudflareSignInState) -> CloudflareSetupStep {
    switch state {
    case .signedOut:
        CloudflareSetupStep(
            line: "Uses your own domain",
            primaryAction: .signIn,
            secondaryAction: nil,
            showsProgress: false
        )
    case let .awaitingBrowserSignIn(signInURL):
        CloudflareSetupStep(
            line: "Finish sign-in in your browser",
            primaryAction: signInURL.map { .openBrowser($0) },
            secondaryAction: .cancel,
            showsProgress: true
        )
    case .provisioningTunnel:
        CloudflareSetupStep(
            line: "Creating the address of this Mac",
            primaryAction: nil,
            secondaryAction: .cancel,
            showsProgress: true
        )
    case let .running(summary):
        CloudflareSetupStep(
            line: summary.accessConfigured
                ? "Signed in · \(summary.hostname)"
                : "Tunnel ready · Add Access policy",
            primaryAction: nil,
            secondaryAction: .signOut,
            showsProgress: false
        )
    case let .failed(failure):
        CloudflareSetupStep(
            line: cloudflareFailureLine(for: failure),
            primaryAction: .retry,
            secondaryAction: nil,
            showsProgress: false
        )
    }
}

private func cloudflareFailureLine(for failure: CloudflareSignInFailure) -> String {
    switch failure {
    case .cloudflaredUnavailable:
        "Cloudflare could not start on this Mac. Check the internet connection, then try again."
    case .signInCancelled:
        "You cancelled the sign-in. Sign in to use Cloudflare."
    case .signInTimedOut:
        "The Cloudflare sign-in took too long. Try again."
    case .certMissingOrInvalid:
        "Cloudflare did not finish the sign-in. Try again."
    case .zoneResolutionFailed:
        "Vetro could not read the selected Cloudflare domain. Try again."
    case .tunnelCreateFailed:
        "Vetro could not create the Cloudflare Tunnel. Try again."
    case .dnsRouteFailed:
        "Vetro could not give this Mac its Cloudflare address. Try again."
    case .tunnelStartFailed:
        "Vetro created the tunnel, but could not start it. Try again."
    }
}

public enum CloudflareSignInURLRejection: Error, Equatable, Sendable {
    case tooLong
    case malformed
    case notHTTPS
    case hasUserInfo
    case hasPort
    case wrongHost
    case wrongPath
    case hasFragment
    case missingCallback
    case invalidQuery
}

private let cloudflareSignInHost = "dash.cloudflare.com"
private let cloudflareSignInPath = "/argotunnel"
private let cloudflareCallbackPrefix = "https://login.cloudflareaccess.org/"

/// Accepts only `https://dash.cloudflare.com/argotunnel?...` with a Cloudflare callback query,
/// no userinfo, no port, and no fragment.
public func parseCloudflaredSignInURL(_ text: String) -> Result<URL, CloudflareSignInURLRejection> {
    guard text.utf8.count <= ControlMessage.maxSignInURLBytes else {
        return .failure(.tooLong)
    }
    let hasUnsafeScalar = text.unicodeScalars.contains { scalar in
        scalar.properties.isWhitespace || scalar.properties.generalCategory == .control
    }
    guard !text.isEmpty, !hasUnsafeScalar, !text.contains("\\"),
          let components = URLComponents(string: text)
    else {
        return .failure(.malformed)
    }
    if let rejection = signInURLPartsRejection(components) {
        return .failure(rejection)
    }
    guard let encodedQuery = components.percentEncodedQuery, !encodedQuery.isEmpty else {
        return .failure(.missingCallback)
    }
    guard encodedQuery.utf8.allSatisfy(isSafeQueryByte) else {
        return .failure(.invalidQuery)
    }
    guard let callbackValue = components.queryItems?.first(where: { $0.name == "callback" })?.value,
          callbackValue.hasPrefix(cloudflareCallbackPrefix),
          callbackValue.count > cloudflareCallbackPrefix.count
    else {
        return .failure(.missingCallback)
    }
    let expected = "https://\(cloudflareSignInHost)\(cloudflareSignInPath)?\(encodedQuery)"
    guard text == expected, let url = components.url else {
        return .failure(.malformed)
    }
    return .success(url)
}

public func extractCloudflaredSignInURL(fromOutputLine line: String) -> URL? {
    guard let start = line.range(of: "https://") else {
        return nil
    }
    let candidate = line[start.lowerBound...].prefix { char in
        !char.isWhitespace
    }
    guard case let .success(url) = parseCloudflaredSignInURL(String(candidate)) else {
        return nil
    }
    return url
}

private func signInURLPartsRejection(_ components: URLComponents) -> CloudflareSignInURLRejection? {
    if components.scheme != "https" {
        return .notHTTPS
    }
    if components.percentEncodedUser != nil || components.percentEncodedPassword != nil {
        return .hasUserInfo
    }
    if components.port != nil {
        return .hasPort
    }
    if components.percentEncodedHost != cloudflareSignInHost {
        return .wrongHost
    }
    if components.percentEncodedPath != cloudflareSignInPath {
        return .wrongPath
    }
    if components.percentEncodedFragment != nil {
        return .hasFragment
    }
    return nil
}

private func isSafeQueryByte(_ byte: UInt8) -> Bool {
    byte >= 0x21 && byte <= 0x7E
}

public enum CloudflareOriginCertError: Error, Equatable, Sendable {
    case missingTokenBlock
    case invalidBase64
    case malformedJSON
    case missingField(String)
}

public struct EphemeralCloudflareOriginCert: Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible {
    public let zoneID: String
    public let accountID: String
    public let apiToken: String
    public let endpoint: String?
    public let originCertificateDER: Data?

    public init(
        zoneID: String,
        accountID: String,
        apiToken: String,
        endpoint: String? = nil,
        originCertificateDER: Data? = nil
    ) {
        self.zoneID = zoneID
        self.accountID = accountID
        self.apiToken = apiToken
        self.endpoint = endpoint
        self.originCertificateDER = originCertificateDER
    }

    public var description: String {
        "EphemeralCloudflareOriginCert(zoneID: \(zoneID), accountID: \(accountID), apiToken: <redacted>)"
    }

    public var debugDescription: String {
        description
    }
}

private struct OriginCertTokenDTO: Decodable {
    let zoneID: String?
    let accountID: String?
    let apiToken: String?
    let endpoint: String?
}

public func parseOriginCertPEM(_ pem: String) -> Result<EphemeralCloudflareOriginCert, CloudflareOriginCertError> {
    guard let tokenBody = extractPEMBlock(from: pem, label: "ARGO TUNNEL TOKEN") else {
        return .failure(.missingTokenBlock)
    }
    guard let tokenData = Data(base64Encoded: tokenBody, options: .ignoreUnknownCharacters), !tokenData.isEmpty else {
        return .failure(.invalidBase64)
    }
    let decoded: OriginCertTokenDTO
    do {
        decoded = try JSONDecoder().decode(OriginCertTokenDTO.self, from: tokenData)
    } catch {
        return .failure(.malformedJSON)
    }
    let zoneID = decoded.zoneID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard isCloudflareIdentifier(zoneID) else {
        return .failure(.missingField("zoneID"))
    }
    let accountID = decoded.accountID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard isCloudflareIdentifier(accountID) else {
        return .failure(.missingField("accountID"))
    }
    let apiToken = decoded.apiToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !apiToken.isEmpty else {
        return .failure(.missingField("apiToken"))
    }
    let endpoint = decoded.endpoint?.trimmingCharacters(in: .whitespacesAndNewlines)
    let certDER = extractPEMBlock(from: pem, label: "CERTIFICATE")
        .flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
    return .success(
        EphemeralCloudflareOriginCert(
            zoneID: zoneID,
            accountID: accountID,
            apiToken: apiToken,
            endpoint: endpoint?.isEmpty == true ? nil : endpoint,
            originCertificateDER: certDER?.isEmpty == true ? nil : certDER
        )
    )
}

private func extractPEMBlock(from pem: String, label: String) -> String? {
    let beginMarker = "-----BEGIN \(label)-----"
    let endMarker = "-----END \(label)-----"
    guard let startRange = pem.range(of: beginMarker) else {
        return nil
    }
    let remainder = pem[startRange.upperBound...]
    guard let endRange = remainder.range(of: endMarker) else {
        return nil
    }
    let body = remainder[..<endRange.lowerBound]
        .unicodeScalars
        .filter { !$0.properties.isWhitespace }
    let joined = String(String.UnicodeScalarView(body))
    return joined.isEmpty ? nil : joined
}
