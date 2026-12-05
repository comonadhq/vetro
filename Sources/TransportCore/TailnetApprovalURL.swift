import CoreProtocol
import Foundation

public struct TailnetApprovalURL: Equatable, Sendable {
    public let url: URL

    fileprivate init(url: URL) {
        self.url = url
    }
}

public enum TailnetApprovalURLRejection: Error, Equatable, Sendable {
    case tooLong
    case malformed
    case notHTTPS
    case hasUserInfo
    case hasPort
    case wrongHost
    case hasQuery
    case hasFragment
    case wrongPath
    case emptyCode
    case invalidCode
}

private let approvalHost = "login.tailscale.com"
private let approvalPathPrefix = "/a/"

/// Passes only `https://login.tailscale.com/a/<code>` of `ControlMessage.maxSignInURLBytes` bytes or fewer,
/// where `<code>` holds ASCII letters, digits, `-` and `_`, with no user info, port, query or fragment.
public func checkSignInApprovalURL(_ text: String) -> Result<TailnetApprovalURL, TailnetApprovalURLRejection> {
    guard text.utf8.count <= ControlMessage.maxSignInURLBytes else {
        return .failure(.tooLong)
    }
    guard let components = URLComponents(string: text) else {
        return .failure(.malformed)
    }
    if let rejection = partsRejection(components) {
        return .failure(rejection)
    }
    let path = components.percentEncodedPath
    guard path.hasPrefix(approvalPathPrefix) else {
        return .failure(.wrongPath)
    }
    let code = path.dropFirst(approvalPathPrefix.count)
    guard !code.isEmpty else {
        return .failure(.emptyCode)
    }
    guard code.utf8.allSatisfy(isApprovalCodeByte) else {
        return .failure(.invalidCode)
    }
    guard text == "https://\(approvalHost)\(path)", let url = components.url else {
        return .failure(.malformed)
    }
    return .success(TailnetApprovalURL(url: url))
}

private func partsRejection(_ components: URLComponents) -> TailnetApprovalURLRejection? {
    if components.scheme != "https" {
        return .notHTTPS
    }
    if components.percentEncodedUser != nil || components.percentEncodedPassword != nil {
        return .hasUserInfo
    }
    if components.port != nil {
        return .hasPort
    }
    if components.percentEncodedHost != approvalHost {
        return .wrongHost
    }
    if components.percentEncodedQuery != nil {
        return .hasQuery
    }
    if components.percentEncodedFragment != nil {
        return .hasFragment
    }
    return nil
}

private func isApprovalCodeByte(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(byte)
        || (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(byte)
        || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
        || byte == UInt8(ascii: "-")
        || byte == UInt8(ascii: "_")
}
