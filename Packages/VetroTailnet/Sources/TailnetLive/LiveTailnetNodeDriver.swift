import CryptoKit
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
import VetroTailnet

/// The `TailnetNodeDriver` on the linked Go tailnet library. The node uses the Tailscale control plane.
public final class LiveTailnetNodeDriver: TailnetNodeDriver {
    private typealias NodeStart = Task<Result<TailnetLibraryNode, TailnetDriverError>, Never>

    private enum Lifecycle {
        case stopped
        case starting(NodeStart)
        case running(TailnetLibraryNode)
    }

    private let controlURL: URL?
    private let lifecycle = Mutex(Lifecycle.stopped)

    public init() {
        controlURL = nil
    }

    @_spi(Testing)
    public init(controlURL: URL) {
        self.controlURL = controlURL
    }

    public func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        let controlURL = controlURL
        let pending = lifecycle.withLock { lifecycle -> NodeStart? in
            switch lifecycle {
            case .running:
                return nil
            case let .starting(pending):
                return pending
            case .stopped:
                let pending = NodeStart { await openNode(configuration, controlURL: controlURL) }
                lifecycle = .starting(pending)
                return pending
            }
        }
        guard let pending else {
            return
        }
        let opened = await pending.value
        lifecycle.withLock { lifecycle in
            guard case let .starting(current) = lifecycle, current == pending else {
                return
            }
            switch opened {
            case let .success(node):
                lifecycle = .running(node)
            case .failure:
                lifecycle = .stopped
            }
        }
        _ = try opened.get()
    }

    public func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        let node = try requireNode()
        let status = try await offCooperativePool { () throws(TailnetLibraryError) in try node.status() }
            .mapError { TailnetDriverError($0) }
            .get()
        return try TailnetNodeStatus(status)
    }

    public func beginInteractiveLogin() async throws(TailnetDriverError) {
        let node = try requireNode()
        try await offCooperativePool { () throws(TailnetLibraryError) in try node.beginLogin() }
            .mapError { TailnetDriverError($0) }
            .get()
    }

    public func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        guard let node = runningNode() else {
            throw .tailscaleLocalAPIUnavailable("the tailnet node is not running")
        }
        let whois = try await offCooperativePool { () throws(TailnetLibraryError) in
            try node.whois(remoteAddress: remoteAddress)
        }
        .mapError(NetworkAdapterError.init(whoisFailure:))
        .get()
        return try TailscalePeerIdentity(whois)
    }

    public func ping(_ peer: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        let node = try requireNode()
        let ping = try await offCooperativePool { () throws(TailnetLibraryError) in
            try node.ping(stableNodeID: peer.rawValue)
        }
        .mapError { TailnetDriverError($0, peer: peer) }
        .get()
        return TailnetPingResult(ping)
    }

    public func logout() async throws(TailnetDriverError) {
        let node = try requireNode()
        try await offCooperativePool { () throws(TailnetLibraryError) in try node.logout() }
            .mapError { TailnetDriverError($0) }
            .get()
    }

    public func stop() async {
        let previous = lifecycle.withLock { lifecycle in
            defer { lifecycle = .stopped }
            return lifecycle
        }
        let stopped: TailnetLibraryNode
        switch previous {
        case .stopped:
            return
        case let .running(node):
            stopped = node
        case let .starting(pending):
            guard case let .success(node) = await pending.value else {
                return
            }
            stopped = node
        }
        _ = await offCooperativePool { () throws(TailnetLibraryError) in try stopped.close() }
    }

    public func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError) {
        let node = try requireNode()
        try await offCooperativePool { () throws(TailnetLibraryError) in
            try node.startRelay(tailnetPort: tailnetPort, loopbackPort: loopbackPort)
        }
        .mapError { TailnetDriverError($0) }
        .get()
    }

    public func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint? {
        guard let node = runningNode(),
              let source = try? node.relaySource(loopbackPort: port)
        else {
            return nil
        }
        return TailnetEndpoint(relaySource: source)
    }

    public func openPacketPath(to peer: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        let node = try requireNode()
        return try await offCooperativePool { () throws(TailnetLibraryError) in
            try node.openPacketPath(stableNodeID: peer.rawValue)
        }
        .mapError { TailnetDriverError($0, peer: peer) }
        .get()
    }

    public func closePacketPath(port: UInt16) async {
        guard let node = runningNode() else {
            return
        }
        _ = await offCooperativePool { () throws(TailnetLibraryError) in try node.closePacketPath(loopbackPort: port) }
    }

    public func closeFlow(loopbackPort: UInt16, peer: TailnetEndpoint) async {
        guard let node = runningNode() else {
            return
        }
        _ = await offCooperativePool { () throws(TailnetLibraryError) in
            try node.closeFlow(loopbackPort: loopbackPort, peerAddress: peer.address, peerPort: peer.port)
        }
    }

    public func closeRelays() async {
        guard let node = runningNode() else {
            return
        }
        _ = await offCooperativePool { () throws(TailnetLibraryError) in try node.closeRelays() }
    }

    private func runningNode() -> TailnetLibraryNode? {
        lifecycle.withLock { lifecycle in
            guard case let .running(node) = lifecycle else {
                return nil
            }
            return node
        }
    }

    private func requireNode() throws(TailnetDriverError) -> TailnetLibraryNode {
        guard let node = runningNode() else {
            throw .notStarted
        }
        return node
    }
}

private func openNode(
    _ configuration: TailnetNodeConfiguration,
    controlURL: URL?
) async -> Result<TailnetLibraryNode, TailnetDriverError> {
    let stateKey = configuration.stateKey.withUnsafeBytes { Data($0) }
    return await offCooperativePool { () throws(TailnetLibraryError) -> TailnetLibraryNode in
        let node = try TailnetLibraryNode(
            hostname: configuration.nodeName.rawValue,
            stateDirectory: configuration.stateDirectory,
            stateKey: stateKey,
            controlURL: controlURL
        )
        do throws(TailnetLibraryError) {
            try node.start()
        } catch {
            try? node.close()
            throw error
        }
        return node
    }
    .mapError { TailnetDriverError($0) }
}

private func offCooperativePool<Reply: Sendable>(
    _ call: @escaping @Sendable () throws(TailnetLibraryError) -> Reply
) async -> Result<Reply, TailnetLibraryError> {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: Result(catching: call))
        }
    }
}
