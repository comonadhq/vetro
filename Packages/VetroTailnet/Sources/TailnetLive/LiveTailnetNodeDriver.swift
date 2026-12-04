import CryptoKit
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
import VetroTailnet

/// The `TailnetNodeDriver` on the linked Go tailnet library. The node uses the Tailscale control plane.
public final class LiveTailnetNodeDriver: TailnetNodeDriver {
    private let controlURL: URL?
    private let runningNode = Mutex<TailnetLibraryNode?>(nil)

    public init() {
        controlURL = nil
    }

    @_spi(Testing)
    public init(controlURL: URL) {
        self.controlURL = controlURL
    }

    public func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        guard runningNode.withLock({ $0 == nil }) else {
            return
        }
        let stateKey = configuration.stateKey.withUnsafeBytes { Data($0) }
        let controlURL = controlURL
        let node = try await offCooperativePool { () throws(TailnetLibraryError) -> TailnetLibraryNode in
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
        .get()
        runningNode.withLock { $0 = node }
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
        guard let node = runningNode.withLock({ $0 }) else {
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
        let stopped = runningNode.withLock { node in
            defer { node = nil }
            return node
        }
        guard let stopped else {
            return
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
        guard let node = runningNode.withLock({ $0 }),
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

    public func closeRelays() async {
        guard let node = runningNode.withLock({ $0 }) else {
            return
        }
        _ = await offCooperativePool { () throws(TailnetLibraryError) in try node.closeRelays() }
    }

    private func requireNode() throws(TailnetDriverError) -> TailnetLibraryNode {
        guard let node = runningNode.withLock({ $0 }) else {
            throw .notStarted
        }
        return node
    }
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
