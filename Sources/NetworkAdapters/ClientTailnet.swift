import Foundation
import TransportCore

public struct TailnetPeerSnapshot: Equatable, Sendable {
    public let stableNodeID: TailnetStableNodeID
    public let dnsName: String
    public let path: TailnetPeerPath

    public init(stableNodeID: TailnetStableNodeID, dnsName: String, path: TailnetPeerPath) {
        self.stableNodeID = stableNodeID
        self.dnsName = dnsName
        self.path = path
    }
}

/// One status read of the running Client node, with the time of the read.
public struct TailnetStatusSnapshot: Equatable, Sendable {
    public let node: TailnetSelf
    public let homeRelayRegion: String?
    public let peers: [TailnetPeerSnapshot]
    public let readAt: Date

    public init(node: TailnetSelf, homeRelayRegion: String?, peers: [TailnetPeerSnapshot], readAt: Date) {
        self.node = node
        self.homeRelayRegion = homeRelayRegion
        self.peers = peers
        self.readAt = readAt
    }
}

/// The Tailnet Node of the Client. It runs only on Personal, in the foreground, with Remote access on.
/// A stop keeps the sign-in. A tailnet route dials a loopback packet path to the stable node ID of the Host,
/// so no OS socket goes to a tailnet address.
public actor ClientTailnet {
    private static let loopbackHost = "127.0.0.1"

    private let driver: any TailnetNodeDriver
    private let runtime: TailnetNodeRuntime
    private let now: @Sendable () -> Date
    private var nodeName: TailnetNodeName
    private var command: TailnetNodeCommand = .stop

    public init(driver: any TailnetNodeDriver, configuration: TailnetNodeConfiguration) {
        self.init(driver: driver, configuration: configuration, polling: .standard)
    }

    init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        polling: TailnetStatusPolling,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.driver = driver
        self.now = now
        nodeName = configuration.nodeName
        runtime = TailnetNodeRuntime(driver: driver, configuration: configuration, polling: polling, now: now)
    }

    public static func command(
        tier: TailnetClientTier,
        presence: TailnetAppPresence,
        remoteAccessOn: Bool
    ) -> TailnetNodeCommand {
        guard remoteAccessOn else {
            return .stop
        }
        return clientNodeCommand(TailnetClientContext(tier: tier, presence: presence))
    }

    public static func state(afterFailedStart error: TailnetDriverError) -> TailnetNodeState {
        tailnetNodeState(from: .failure(error), now: Date())
    }

    public func stateUpdates() async -> AsyncStream<TailnetNodeState> {
        await runtime.stateUpdates()
    }

    public func apply(
        tier: TailnetClientTier,
        presence: TailnetAppPresence,
        remoteAccessOn: Bool
    ) async throws(TailnetDriverError) {
        command = Self.command(tier: tier, presence: presence, remoteAccessOn: remoteAccessOn)
        switch command {
        case .run:
            try await runtime.start()
        case .stop:
            await runtime.stop()
        }
    }

    public func signIn(nodeName nextName: TailnetNodeName) async throws(TailnetDriverError) {
        try requireRunCommand()
        if nextName != nodeName {
            nodeName = nextName
            await runtime.stop()
            await runtime.rename(to: nextName)
        }
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.signIn()
        }
    }

    public func restart() async throws(TailnetDriverError) {
        try requireRunCommand()
        await runtime.stop()
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.start()
        }
    }

    public func useAnotherAccount() async throws(TailnetDriverError) {
        try requireRunCommand()
        try await runtime.signOut()
        try await startWhileCommanded { () throws(TailnetDriverError) in
            try await runtime.signIn()
        }
    }

    private func requireRunCommand() throws(TailnetDriverError) {
        guard command == .run else {
            throw .notStarted
        }
    }

    private func startWhileCommanded(
        _ start: () async throws(TailnetDriverError) -> Void
    ) async throws(TailnetDriverError) {
        try await stopUnlessCommanded()
        try await start()
        try await stopUnlessCommanded()
    }

    private func stopUnlessCommanded() async throws(TailnetDriverError) {
        guard command == .run else {
            await runtime.stop()
            throw .notStarted
        }
    }

    public func ping(_ peer: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        guard command == .run else {
            throw .notStarted
        }
        return try await driver.ping(peer)
    }

    public func statusSnapshot() async throws(TailnetDriverError) -> TailnetStatusSnapshot? {
        guard command == .run else {
            return nil
        }
        let status = try await driver.status()
        guard status.backendState == .running, let node = status.selfNode else {
            return nil
        }
        return TailnetStatusSnapshot(
            node: node,
            homeRelayRegion: status.homeRelayRegion,
            peers: status.peers.map { peer in
                TailnetPeerSnapshot(
                    stableNodeID: peer.stableNodeID,
                    dnsName: peer.dnsName,
                    path: classifyPeerPath(peer.pathInput)
                )
            },
            readAt: now()
        )
    }

    /// The loopback endpoint of a packet path to the Host of `route`, or `nil` while the node does not run.
    /// It tries the saved stable node ID first, then the peer that has the MagicDNS name of the route.
    public func dialEndpoint(for route: TailnetRoute, stableNodeID: TailnetStableNodeID?) async -> QuicDialEndpoint? {
        guard command == .run, case .running = await runtime.state else {
            return nil
        }
        if let stableNodeID, let endpoint = await packetPath(to: stableNodeID) {
            return endpoint
        }
        guard let peers = try? await driver.status().peers,
              let named = peers.first(where: { (try? TailnetRoute(magicDNSName: $0.dnsName)) == route }),
              named.stableNodeID != stableNodeID
        else {
            return nil
        }
        return await packetPath(to: named.stableNodeID)
    }

    private func packetPath(to peer: TailnetStableNodeID) async -> QuicDialEndpoint? {
        do throws(TailnetDriverError) {
            let port = try await driver.openPacketPath(to: peer)
            return QuicDialEndpoint(host: Self.loopbackHost, port: port)
        } catch {
            return nil
        }
    }
}
