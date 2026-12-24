import CryptoKit
import Foundation
import Network
import TransportCore

/// The Tailnet Node of the Host. It relays tailnet port 47800 into a loopback QUIC listener.
/// The served arbiter has a peer verifier while the node runs. A node loss ends each tailnet Session.
/// Each later status read of a running node checks each tailnet peer again.
public actor HostTailnet {
    private struct Served {
        let arbiter: HostSessionArbiter
        let loopbackPort: UInt16
        var relayedNode: RelayedNode?
    }

    private struct RelayedNode: Equatable {
        let stableNodeID: TailnetStableNodeID
        let loginName: String
        let addresses: [String]

        init?(_ state: TailnetNodeState) {
            guard case let .running(node) = state else {
                return nil
            }
            stableNodeID = node.stableNodeID
            loginName = node.account.loginName
            addresses = node.addresses
        }
    }

    let driver: any TailnetNodeDriver
    private let runtime: TailnetNodeRuntime
    private var served: Served?
    private var servingGeneration: UInt64 = 0
    private var followTask: Task<Void, Never>?
    private var peerCheckTask: Task<Void, Never>?
    private var isChangingNode = false
    private var nodeChangeWaiters: [CheckedContinuation<Void, Never>] = []

    /// Each Sign Out and each state reset calls `renewStateKey`, so the next sign-in uses a new state key.
    public init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        renewStateKey: @escaping TailnetStateKeyRenewal
    ) {
        self.init(driver: driver, configuration: configuration, polling: .standard, renewStateKey: renewStateKey)
    }

    init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        polling: TailnetStatusPolling,
        renewStateKey: @escaping TailnetStateKeyRenewal = { SymmetricKey(size: .bits256) }
    ) {
        self.driver = driver
        runtime = TailnetNodeRuntime(
            driver: driver,
            configuration: configuration,
            polling: polling,
            renewStateKey: renewStateKey
        )
    }

    public func stateUpdates() async -> AsyncStream<TailnetNodeState> {
        await runtime.stateUpdates()
    }

    /// Yields the status of each later node status read, every 2 s while the node runs.
    /// A failed read and a read that a stop or a reset supersedes yield nothing.
    public func statusUpdates() async -> AsyncStream<TailnetNodeStatus> {
        await runtime.statusUpdates()
    }

    /// A Sign Out or a state reset in progress ends before the sign-in starts, so the sign-in uses the new state key.
    public func signIn() async throws(TailnetDriverError) {
        await untilNodeChangeEnds()
        try await runtime.signIn()
    }

    /// Ends each tailnet Session, logs the node out, stops it, removes its state files and clears
    /// the node ID of each Pairing in `pairings`. Each Pairing, its key and each LAN Session stay.
    /// A stopped node opens from its state for the logout, with no relay.
    /// A stopped node with no saved state makes no logout and throws `logoutFailed(.notStarted)`.
    /// After a logout that passed, a second call only erases what stays and does not log out again.
    /// A tailnet node ID save in progress ends before the logout, and no later save can start.
    /// A restart of a Rename in progress ends before the Sign Out starts.
    public func signOut(pairings: any PeerStore) async throws(TailnetSignOutError) {
        await beginNodeChange()
        defer {
            endNodeChange()
        }
        await detach()
        let nodeFailure: TailnetSignOutError?
        do throws(TailnetSignOutError) {
            try await runtime.signOut()
            nodeFailure = nil
        } catch {
            nodeFailure = error
        }
        do throws(NetworkAdapterError) {
            try await pairings.clearTailnetNodeIDs()
        } catch {
            throw nodeFailure ?? .nodeIDsRemain(error)
        }
        if let nodeFailure {
            throw nodeFailure
        }
    }

    /// Gives each next start `nodeName`. A serving node restarts on its state with it,
    /// so it keeps its stable node ID. Each tailnet Session ends during the restart.
    public func rename(to nodeName: TailnetNodeName) async throws(TailnetDriverError) {
        await runtime.rename(to: nodeName)
        guard let current = served else {
            return
        }
        servingGeneration &+= 1
        let generation = servingGeneration
        followTask?.cancel()
        followTask = nil
        served?.relayedNode = nil
        await driver.closeRelays()
        await current.arbiter.setTailnetPeerVerifier(nil)
        guard generation == servingGeneration else {
            return
        }
        await beginNodeChange()
        defer {
            endNodeChange()
        }
        guard generation == servingGeneration else {
            return
        }
        await runtime.stop()
        guard generation == servingGeneration else {
            return
        }
        let restartFailure: TailnetDriverError?
        do throws(TailnetDriverError) {
            try await runtime.start()
            restartFailure = nil
        } catch {
            restartFailure = error
        }
        if generation == servingGeneration {
            await followStates(generation: generation)
        }
        if let restartFailure {
            throw restartFailure
        }
    }

    /// Reads the node status now: the identity of this node, its home relay and the path inputs of each peer.
    public func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        try await driver.status()
    }

    /// Pings one peer by its stable node ID, so that the next status read shows its current path.
    public func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        try await driver.ping(node)
    }

    /// Starts the node from its stored sign-in and relays its tailnet port 47800 into `quicLoopbackPort`.
    /// It returns after the first status read applies. A second call replaces the listener and the arbiter.
    public func serve(quicLoopbackPort: UInt16, arbiter: HostSessionArbiter) async throws(TailnetDriverError) {
        await detach()
        let generation = servingGeneration
        served = Served(arbiter: arbiter, loopbackPort: quicLoopbackPort, relayedNode: nil)
        await untilNodeChangeEnds()
        guard generation == servingGeneration else {
            return
        }
        do throws(TailnetDriverError) {
            try await runtime.start()
        } catch {
            if generation == servingGeneration {
                served = nil
            }
            throw error
        }
        guard generation == servingGeneration else {
            return
        }
        await followStates(generation: generation)
    }

    public func stopServing() async {
        await detach()
        await runtime.stop()
    }

    /// Stops the node and removes the files in its state directory. The node is then signed out,
    /// so the next sign-in makes a new node with a new stable node ID.
    public func resetState() async throws(TailnetDriverError) {
        await beginNodeChange()
        defer {
            endNodeChange()
        }
        await detach()
        try await runtime.reset()
    }

    public static func state(afterFailedStart error: TailnetDriverError) -> TailnetNodeState {
        tailnetNodeState(from: .failure(error), now: Date())
    }

    private func beginNodeChange() async {
        guard isChangingNode else {
            isChangingNode = true
            return
        }
        await withCheckedContinuation { nodeChangeWaiters.append($0) }
    }

    private func endNodeChange() {
        guard nodeChangeWaiters.isEmpty else {
            nodeChangeWaiters.removeFirst().resume()
            return
        }
        isChangingNode = false
    }

    private func untilNodeChangeEnds() async {
        await beginNodeChange()
        endNodeChange()
    }

    private func detach() async {
        servingGeneration &+= 1
        let following = followTask
        let detached = served
        followTask = nil
        served = nil
        following?.cancel()
        await following?.value
        guard let detached else {
            return
        }
        await driver.closeRelays()
        await detached.arbiter.setTailnetPeerVerifier(nil)
        await detached.arbiter.untilTailnetNodeIDWritesEnd()
    }

    private func followStates(generation: UInt64) async {
        let updates = await runtime.stateUpdates()
        await follow(runtime.state, generation: generation)
        guard generation == servingGeneration else {
            return
        }
        followTask = Task { [weak self] in
            for await state in updates {
                await self?.follow(state, generation: generation)
            }
        }
    }

    private func checkPeers(of arbiter: HostSessionArbiter) {
        guard peerCheckTask == nil else {
            return
        }
        peerCheckTask = Task {
            await arbiter.recheckTailnetPeers()
            peerCheckTask = nil
        }
    }

    private func follow(_ state: TailnetNodeState, generation: UInt64) async {
        guard generation == servingGeneration,
              let current = served,
              state.endsTailnetSessions || RelayedNode(state) != nil
        else {
            return
        }
        let target = RelayedNode(state)
        guard target != current.relayedNode else {
            if target != nil {
                checkPeers(of: current.arbiter)
            }
            return
        }
        await driver.closeRelays()
        var relayed: RelayedNode?
        if let target, generation == servingGeneration {
            do throws(TailnetDriverError) {
                try await driver.startRelay(tailnetPort: TailnetRoute.vetroPort, loopbackPort: current.loopbackPort)
                relayed = target
            } catch {
                relayed = nil
            }
        }
        guard generation == servingGeneration else {
            return
        }
        if relayed != nil || current.relayedNode != nil {
            let verifier: (any TailnetPeerVerifier)? = relayed.map { _ in TailnetNodeVerifier(driver: driver) }
            await current.arbiter.setTailnetPeerVerifier(verifier, signerLoginName: relayed?.loginName)
        }
        if generation == servingGeneration {
            served?.relayedNode = relayed
        }
    }
}

private struct TailnetNodeVerifier: TailnetPeerVerifier {
    let driver: any TailnetNodeDriver

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        try await driver.whois(remoteAddress: remoteAddress)
    }
}

public extension HostQuicServer {
    /// A listener on `127.0.0.1` for the relay flows of `tailnetRelay`. Each connection is a tailnet flow.
    /// A connection whose loopback port has no relay flow fails before Noise.
    init(arbiter: HostSessionArbiter, tailnetRelay: HostTailnet) {
        self.init(arbiter: arbiter, configuration: HostQuicConfiguration(), ingress: .tailnetRelay(tailnetRelay.driver))
    }
}

enum HostQuicIngressKind: Equatable, Sendable {
    case network
    case tailnetRelay
}

enum HostQuicIngress: Sendable {
    case network(remoteAddress: @Sendable (NWConnection) -> String?, localHost: NWEndpoint.Host? = nil)
    case tailnetRelay(any TailnetNodeDriver)

    var kind: HostQuicIngressKind {
        switch self {
        case .network:
            .network
        case .tailnetRelay:
            .tailnetRelay
        }
    }

    func makeListener(port: UInt16) throws(NetworkAdapterError) -> NWListener {
        switch self {
        case let .network(_, localHost):
            try makeHostNWListener(port: port, localHost: localHost)
        case .tailnetRelay:
            try makeHostNWListener(port: port, localHost: .ipv4(.loopback))
        }
    }

    func source(of connection: NWConnection) -> (remoteAddress: String?, relayFlow: RelayFlow?) {
        switch self {
        case let .network(remoteAddress, _):
            return (remoteAddress(connection), nil)
        case let .tailnetRelay(driver):
            let flow = classifyRelayFlow(connection.endpoint, driver: driver)
            return (flow?.peer.address, flow)
        }
    }

    func closeRelayFlow(_ flow: RelayFlow?, after rejection: IncomingRejection) async {
        guard case let .tailnetRelay(driver) = self, let flow else {
            return
        }
        switch rejection {
        case .peerRejected:
            await driver.closeFlow(loopbackPort: flow.loopbackPort, peer: flow.peer)
        case .handshakeFailed:
            return
        }
    }
}

enum IncomingRejection: Error, Equatable, Sendable {
    case peerRejected(NetworkAdapterError)
    case handshakeFailed(NetworkAdapterError)

    var reason: NetworkAdapterError {
        switch self {
        case let .peerRejected(reason), let .handshakeFailed(reason):
            reason
        }
    }
}

struct RelayFlow: Equatable, Sendable {
    let loopbackPort: UInt16
    let peer: TailnetEndpoint
}

func classifyRelayFlow(_ source: NWEndpoint, driver: any TailnetNodeDriver) -> RelayFlow? {
    guard case let .hostPort(.ipv4(sourceAddress), port) = source, sourceAddress.isLoopback,
          let peer = driver.tailnetSource(ofLoopbackPort: port.rawValue),
          TailscaleAddressClassifier.isTailscaleIPAddress(peer.address)
    else {
        return nil
    }
    return RelayFlow(loopbackPort: port.rawValue, peer: peer)
}
