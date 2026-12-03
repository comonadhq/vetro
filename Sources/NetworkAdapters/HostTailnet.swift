import Foundation
import Network
import TransportCore

/// Owns the Tailnet Node of the Host: sign-in, the packet relay into the QUIC listener,
/// and the `/whois` verifier of the arbiter. The Host has no tier gate.
///
/// The arbiter has a verifier only while the node is `running`. Each change of node identity,
/// and each exit from `running`, replaces or removes the verifier, which evicts tailnet sessions.
public actor HostTailnet {
    private let runtime: TailnetNodeRuntime
    private let driver: any TailnetNodeDriver
    private var servedArbiter: HostSessionArbiter?
    private var verifiedNode: TailnetSelf?
    private var stateTask: Task<Void, Never>?

    /// The `remoteAddressExtractor` for `HostQuicServer`. A relay connection gives its tailnet
    /// peer address. Any other connection gives its source IP, as before.
    public let remoteAddressExtractor: @Sendable (NWConnection) -> String?

    public init(driver: any TailnetNodeDriver, configuration: TailnetNodeConfiguration) {
        self.driver = driver
        runtime = TailnetNodeRuntime(driver: driver, configuration: configuration)
        remoteAddressExtractor = { connection in
            Self.remoteAddress(of: connection, driver: driver)
        }
    }

    public func stateUpdates() -> AsyncStream<TailnetNodeState> {
        fatalError("not implemented")
    }

    public func signIn() async {
        fatalError("not implemented")
    }

    public func signOut() async {
        fatalError("not implemented")
    }

    /// Resumes the node from its stored login, relays `TailnetRoute.vetroPort` into
    /// `quicLoopbackPort`, and keeps the verifier of `arbiter` in step with the node identity.
    /// A second call replaces the relay target and the arbiter.
    public func serve(quicLoopbackPort _: UInt16, arbiter _: HostSessionArbiter) async {
        fatalError("not implemented")
    }

    public func stopServing() async {
        fatalError("not implemented")
    }

    private static func remoteAddress(of _: NWConnection, driver _: any TailnetNodeDriver) -> String? {
        fatalError("not implemented")
    }

    private func follow(_: TailnetNodeState) async {
        fatalError("not implemented")
    }
}

struct TailnetNodeVerifier: TailscaleLocalAPIClient {
    let driver: any TailnetNodeDriver
    let node: TailnetSelf

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        fatalError("not implemented")
    }

    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        fatalError("not implemented")
    }
}
