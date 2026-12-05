import CryptoKit
import Foundation
import TransportCore

public enum TailnetDriverError: Error, Equatable, Sendable {
    case notStarted
    case stateUnreadable
    case peerNotFound(TailnetStableNodeID)
    case relayFailed(String)
    case library(code: Int32, message: String)
}

public struct TailnetNodeConfiguration: Equatable, Sendable {
    public let nodeName: TailnetNodeName
    public let stateDirectory: URL
    public let stateKey: SymmetricKey

    public init(nodeName: TailnetNodeName, stateDirectory: URL, stateKey: SymmetricKey) {
        self.nodeName = nodeName
        self.stateDirectory = stateDirectory
        self.stateKey = stateKey
    }
}

public enum TailnetPingResult: Equatable, Sendable {
    case reply(latency: Duration)
    case timedOut
}

public struct TailnetPeerStatus: Equatable, Sendable {
    public let stableNodeID: TailnetStableNodeID
    public let hostName: String
    public let dnsName: String
    public let pathInput: TailnetPeerPathInput
    public let lastPing: TailnetPingResult?

    public init(
        stableNodeID: TailnetStableNodeID,
        hostName: String,
        dnsName: String,
        pathInput: TailnetPeerPathInput,
        lastPing: TailnetPingResult?
    ) {
        self.stableNodeID = stableNodeID
        self.hostName = hostName
        self.dnsName = dnsName
        self.pathInput = pathInput
        self.lastPing = lastPing
    }
}

/// One status read of the Tailnet Node. `signInURL` is set while a sign-in waits.
/// `homeRelayRegion` is the region code of the home relay, or `nil` before the node picks one.
public struct TailnetNodeStatus: Equatable, Sendable {
    public let backendState: TailnetBackendState
    public let signInURL: URL?
    public let selfNode: TailnetSelf?
    public let homeRelayRegion: String?
    public let peers: [TailnetPeerStatus]

    public init(
        backendState: TailnetBackendState,
        signInURL: URL?,
        selfNode: TailnetSelf?,
        homeRelayRegion: String?,
        peers: [TailnetPeerStatus]
    ) {
        self.backendState = backendState
        self.signInURL = signInURL
        self.selfNode = selfNode
        self.homeRelayRegion = homeRelayRegion
        self.peers = peers
    }
}

public struct TailnetEndpoint: Hashable, Sendable {
    public let address: String
    public let port: UInt16

    public init(address: String, port: UInt16) {
        self.address = address
        self.port = port
    }
}

/// The seam to the Vetro Go tailnet library. It addresses each peer by its stable node ID.
///
/// - `start` reads the stored sign-in. With none, `status` reports `needsLogin` until `beginInteractiveLogin`.
/// - `stop` closes each node socket and keeps the sign-in. `logout` removes the sign-in.
/// - The Host relay sends each tailnet UDP flow on `tailnetPort` from its own loopback socket to `loopbackPort`.
///   `tailnetSource` maps that socket port back to the tailnet peer, with no suspension point.
///   `closeFlow` closes the relay flow of `peer` that sends from `loopbackPort` a short fixed time after the call.
///   It keeps each other flow, also a later flow of another peer on that port. Until then, a denial reply still
///   reaches that peer. Traffic does not delay the close.
/// - `openPacketPath` returns a loopback UDP port that sends to the peer on the Host relay port.
///   `closePacketPath` closes the path on that port. `stop` closes each path.
public protocol TailnetNodeDriver: Sendable {
    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError)
    func status() async throws(TailnetDriverError) -> TailnetNodeStatus
    func beginInteractiveLogin() async throws(TailnetDriverError)
    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity
    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult
    func logout() async throws(TailnetDriverError)
    func stop() async
    func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError)
    func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint?
    func closeFlow(loopbackPort: UInt16, peer: TailnetEndpoint) async
    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16
    func closePacketPath(port: UInt16) async
    func closeRelays() async
}
