import Foundation
import TransportCore

public enum ClientTailnetError: Error, Equatable, Sendable {
    case remoteRouteNotAllowed
    case notSignedIn(TailnetSignedOutReason)
    case awaitingLogin(TailnetLoginURL)
    case awaitingApproval
    case hostNotInTailnet(expected: TailnetDomain, signedIn: TailnetDomain)
    case unavailable(TailnetFailure)
    case timedOut
    case driver(TailnetDriverError)
}

/// A loopback UDP target for `ClientQuicTransport`. The packet path forwards it to the Host relay.
public struct TailnetDialTarget: Equatable, Sendable {
    public static let loopbackHost = "127.0.0.1"

    public let route: TailnetRoute
    public let loopbackPort: UInt16

    public init(route: TailnetRoute, loopbackPort: UInt16) {
        self.route = route
        self.loopbackPort = loopbackPort
    }
}

/// Owns the Tailnet Node of the Client. Each call that can open a socket awaits
/// `isRemoteRouteAllowed` first. A Free Client thus never starts the node and never dials.
/// `revoke` stops the node and every packet path when Personal access ends.
public actor ClientTailnet {
    private let runtime: TailnetNodeRuntime
    private let driver: any TailnetNodeDriver
    private let isRemoteRouteAllowed: @Sendable () async -> Bool

    public init(
        driver: any TailnetNodeDriver,
        configuration: TailnetNodeConfiguration,
        isRemoteRouteAllowed: @escaping @Sendable () async -> Bool
    ) {
        self.driver = driver
        self.isRemoteRouteAllowed = isRemoteRouteAllowed
        runtime = TailnetNodeRuntime(driver: driver, configuration: configuration)
    }

    public func stateUpdates() -> AsyncStream<TailnetNodeState> {
        fatalError("not implemented")
    }

    /// Starts the node and asks for a login URL. The URL arrives as `awaitingLogin` on `stateUpdates`.
    public func signIn() async throws(ClientTailnetError) {
        fatalError("not implemented")
    }

    public func signOut() async {
        fatalError("not implemented")
    }

    /// Starts the node from its stored login when needed, waits up to `timeout` for `running`,
    /// and opens a packet path to `route`. The call never starts an interactive login.
    /// A Host that the node cannot see gives `hostNotInTailnet`.
    public func dialTarget(
        for _: TailnetRoute,
        timeout _: Duration
    ) async throws(ClientTailnetError) -> TailnetDialTarget {
        fatalError("not implemented")
    }

    public func revoke() async {
        fatalError("not implemented")
    }
}
