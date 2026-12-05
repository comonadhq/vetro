import Foundation
import VetroTailnetGo

/// A failure that the Go tailnet library reports, with the code that `VetroTailnetGo.h` names.
/// A reply that does not decode gives `failed`.
public struct TailnetLibraryError: Error, Equatable, Sendable {
    public enum Code: String, Sendable {
        case unknownHandle
        case invalidConfig
        case notStarted
        case peerNotFound
        case stateUnreadable
        case relayFailed
        case failed
    }

    public let code: Code
    public let message: String

    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }
}

/// One node of the Go tailnet library. Each call blocks until the library answers.
/// `close` frees the handle, and each later call throws `unknownHandle`.
public struct TailnetLibraryNode: Sendable {
    private let handle: Int64

    /// Opens the sealed node state in `stateDirectory` and sends nothing to the network.
    /// A `nil` control URL selects the Tailscale control plane.
    public init(
        hostname: String,
        stateDirectory: URL,
        stateKey: Data,
        controlURL: URL?
    ) throws(TailnetLibraryError) {
        let configuration = try encodeConfiguration(
            LibraryConfiguration(
                hostname: hostname,
                dir: stateDirectory.path(percentEncoded: false),
                stateKey: stateKey,
                controlURL: controlURL?.absoluteString
            )
        )
        var handle: Int64 = 0
        try check(configuration.withCString { VetroTailnetNew($0, &handle) })
        self.handle = handle
    }

    public func start() throws(TailnetLibraryError) {
        try check(VetroTailnetStart(handle))
    }

    public func status() throws(TailnetLibraryError) -> TailnetLibraryStatus {
        try reply(TailnetLibraryStatus.self) { VetroTailnetStatus(handle, $0) }
    }

    public func beginLogin() throws(TailnetLibraryError) {
        try check(VetroTailnetBeginLogin(handle))
    }

    public func whois(remoteAddress: String) throws(TailnetLibraryError) -> TailnetLibraryWhois {
        try reply(TailnetLibraryWhois.self) { whois in
            remoteAddress.withCString { VetroTailnetWhois(handle, $0, whois) }
        }
    }

    public func ping(stableNodeID: String) throws(TailnetLibraryError) -> TailnetLibraryPing {
        try reply(TailnetLibraryPing.self) { ping in
            stableNodeID.withCString { VetroTailnetPing(handle, $0, ping) }
        }
    }

    public func logout() throws(TailnetLibraryError) {
        try check(VetroTailnetLogout(handle))
    }

    public func close() throws(TailnetLibraryError) {
        try check(VetroTailnetClose(handle))
    }

    public func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) throws(TailnetLibraryError) {
        try check(VetroTailnetStartRelay(handle, tailnetPort, loopbackPort))
    }

    /// The tailnet `ip:port` of the relay flow that sends from `loopbackPort`, or `nil` for no flow.
    public func relaySource(loopbackPort: UInt16) throws(TailnetLibraryError) -> String? {
        var source: UnsafeMutablePointer<CChar>?
        try check(VetroTailnetRelaySource(handle, loopbackPort, &source))
        return source.map(takeString)
    }

    public func closeFlow(loopbackPort: UInt16, peerAddress: String, peerPort: UInt16) throws(TailnetLibraryError) {
        try check(peerAddress.withCString { VetroTailnetCloseFlow(handle, loopbackPort, $0, peerPort) })
    }

    public func closeRelays() throws(TailnetLibraryError) {
        try check(VetroTailnetCloseRelays(handle))
    }

    public func openPacketPath(stableNodeID: String) throws(TailnetLibraryError) -> UInt16 {
        var loopbackPort: UInt16 = 0
        try check(stableNodeID.withCString { VetroTailnetOpenPacketPath(handle, $0, &loopbackPort) })
        return loopbackPort
    }

    public func closePacketPath(loopbackPort: UInt16) throws(TailnetLibraryError) {
        try check(VetroTailnetClosePacketPath(handle, loopbackPort))
    }
}

private struct LibraryConfiguration: Encodable {
    let hostname: String
    let dir: String
    let stateKey: Data
    let controlURL: String?
}

private struct LibraryFailure: Decodable {
    let code: String
    let message: String
}

private func encodeConfiguration(_ configuration: LibraryConfiguration) throws(TailnetLibraryError) -> String {
    guard let data = try? JSONEncoder().encode(configuration),
          let json = String(bytes: data, encoding: .utf8)
    else {
        throw TailnetLibraryError(code: .invalidConfig, message: "the node configuration does not encode as JSON")
    }
    return json
}

private func check(_ failure: UnsafeMutablePointer<CChar>?) throws(TailnetLibraryError) {
    guard let failure else {
        return
    }
    let text = takeString(failure)
    guard let decoded = try? JSONDecoder().decode(LibraryFailure.self, from: Data(text.utf8)) else {
        throw TailnetLibraryError(code: .failed, message: text)
    }
    throw TailnetLibraryError(
        code: TailnetLibraryError.Code(rawValue: decoded.code) ?? .failed,
        message: decoded.message
    )
}

private func reply<Reply: Decodable>(
    _: Reply.Type,
    _ call: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> UnsafeMutablePointer<CChar>?
) throws(TailnetLibraryError) -> Reply {
    var json: UnsafeMutablePointer<CChar>?
    try check(call(&json))
    guard let json else {
        throw TailnetLibraryError(code: .failed, message: "the library gave no reply")
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    do {
        return try decoder.decode(Reply.self, from: Data(takeString(json).utf8))
    } catch {
        throw TailnetLibraryError(code: .failed, message: "the library reply does not decode: \(error)")
    }
}

private func takeString(_ pointer: UnsafeMutablePointer<CChar>) -> String {
    defer { VetroTailnetFreeString(pointer) }
    return String(cString: pointer)
}
