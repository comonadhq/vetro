import Foundation
import NetworkAdapters
import Synchronization
import TransportCore

final class FakeTailnetNodeDriver: TailnetNodeDriver {
    struct RelayTarget: Equatable, Sendable {
        let tailnetPort: UInt16
        let loopbackPort: UInt16
    }

    struct Calls: Equatable, Sendable {
        var startedConfigurations: [TailnetNodeConfiguration] = []
        var interactiveLoginCount = 0
        var logoutCount = 0
        var stopCount = 0
        var relay: RelayTarget?
        var openedRoutes: [TailnetRoute] = []
        var closeRelaysCount = 0
    }

    struct World: Sendable {
        var peers: [TailnetAddress: TailscalePeerIdentity] = [:]
        var relaySources: [UInt16: TailnetEndpoint] = [:]
        var reachableRoutes: [TailnetRoute: UInt16] = [:]
        var startError: TailnetDriverError?
    }

    private let calls = Mutex(Calls())
    private let world: Mutex<World>
    private let stream: AsyncStream<TailnetBackendSnapshot>
    private let continuation: AsyncStream<TailnetBackendSnapshot>.Continuation

    init(world: World = World()) {
        self.world = Mutex(world)
        (stream, continuation) = AsyncStream.makeStream(of: TailnetBackendSnapshot.self)
    }

    var recordedCalls: Calls {
        calls.withLock { $0 }
    }

    func emit(_ snapshot: TailnetBackendSnapshot) {
        continuation.yield(snapshot)
    }

    func updateWorld(_ change: @Sendable (inout World) -> Void) {
        world.withLock { change(&$0) }
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        calls.withLock { $0.startedConfigurations.append(configuration) }
        if let error = world.withLock({ $0.startError }) {
            throw error
        }
    }

    func snapshots() -> AsyncStream<TailnetBackendSnapshot> {
        stream
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        calls.withLock { $0.interactiveLoginCount += 1 }
    }

    func logout() async throws(TailnetDriverError) {
        calls.withLock { $0.logoutCount += 1 }
    }

    func stop() async {
        calls.withLock { $0.stopCount += 1 }
        continuation.finish()
    }

    func whois(_ address: TailnetAddress) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        guard let identity = world.withLock({ $0.peers[address] }) else {
            throw .tailscalePeerDenied("fake whois has no peer for \(address.rawValue)")
        }
        return identity
    }

    func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError) {
        calls.withLock { $0.relay = RelayTarget(tailnetPort: tailnetPort, loopbackPort: loopbackPort) }
    }

    func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint? {
        world.withLock { $0.relaySources[port] }
    }

    func openPacketPath(to route: TailnetRoute) async throws(TailnetDriverError) -> UInt16 {
        calls.withLock { $0.openedRoutes.append(route) }
        guard let port = world.withLock({ $0.reachableRoutes[route] }) else {
            throw .peerNotFound(route)
        }
        return port
    }

    func closeRelays() async {
        calls.withLock { $0.closeRelaysCount += 1 }
    }
}
