import Foundation
import TransportCore

public enum TailnetDriverError: Error, Equatable, Sendable {
    case notStarted
    case invalidAddress(String)
    case peerNotFound(TailnetRoute)
    case relayFailed(String)
    case library(code: Int32, message: String)
}

/// A tailnet IP address in `100.64.0.0/10` or `fd7a:115c:a1e0::/48`, in normalized text form.
public struct TailnetAddress: Hashable, Sendable {
    public let rawValue: String

    public init(parsing _: String) throws(TailnetDriverError) {
        fatalError("not implemented")
    }
}

public struct TailnetEndpoint: Hashable, Sendable {
    public let address: TailnetAddress
    public let port: UInt16

    public init(address: TailnetAddress, port: UInt16) {
        self.address = address
        self.port = port
    }
}

/// A 32-byte key from the Keychain. The library encrypts its node state file with it.
public struct TailnetStateKey: Equatable, Sendable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes _: Data) throws(TailnetDriverError) {
        fatalError("not implemented")
    }
}

public struct TailnetNodeConfiguration: Equatable, Sendable {
    public let nodeName: TailnetNodeName
    public let stateDirectory: URL
    public let stateKey: TailnetStateKey

    public init(nodeName: TailnetNodeName, stateDirectory: URL, stateKey: TailnetStateKey) {
        self.nodeName = nodeName
        self.stateDirectory = stateDirectory
        self.stateKey = stateKey
    }
}

/// The seam to the Vetro-owned Go tailnet library. The live adapter wraps its C ABI.
/// Only `HostTailnet` and `ClientTailnet` call it. The library never uploads logs.
///
/// - `start` reads the stored login. With no stored login, the node reports `needsLogin`
///   and makes no control call until `beginInteractiveLogin`.
/// - `snapshots` has one consumer and ends after `stop`.
/// - The Host relay forwards each tailnet UDP flow on `tailnetPort` from its own loopback socket.
///   `tailnetSource` maps that socket port back to the tailnet peer, without a suspension point.
/// - The Client packet path returns a loopback UDP port that forwards to the route on `vetroPort`.
public protocol TailnetNodeDriver: Sendable {
    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError)
    func snapshots() -> AsyncStream<TailnetBackendSnapshot>
    func beginInteractiveLogin() async throws(TailnetDriverError)
    func logout() async throws(TailnetDriverError)
    func stop() async
    func whois(_ address: TailnetAddress) async throws(NetworkAdapterError) -> TailscalePeerIdentity
    func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError)
    func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint?
    func openPacketPath(to route: TailnetRoute) async throws(TailnetDriverError) -> UInt16
    func closeRelays() async
}
