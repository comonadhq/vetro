import Foundation

/// The backend phase that the tailnet library reports. The library adapter parses it at the system edge.
public enum TailnetBackendPhase: Equatable, Sendable {
    case noState
    case stopped
    case starting
    case needsLogin
    case needsMachineAuth
    case running
}

/// An HTTPS login URL from the tailnet control server.
public struct TailnetLoginURL: Hashable, Sendable {
    public let url: URL

    public init(validating _: URL) throws(TailnetParseError) {
        fatalError("not implemented")
    }
}

/// The identity of the Tailnet Node on this device while it runs.
public struct TailnetSelf: Equatable, Sendable {
    public let stableNodeID: String
    public let node: TailnetNodeName
    public let domain: TailnetDomain
    public let loginName: String
    public let keyExpiry: Date?

    public init(
        stableNodeID: String,
        node: TailnetNodeName,
        domain: TailnetDomain,
        loginName: String,
        keyExpiry: Date?
    ) {
        self.stableNodeID = stableNodeID
        self.node = node
        self.domain = domain
        self.loginName = loginName
        self.keyExpiry = keyExpiry
    }

    public var route: TailnetRoute {
        fatalError("not implemented")
    }
}

public enum TailnetFailure: Equatable, Sendable {
    case controlUnreachable
    case stateUnreadable
    case library(code: Int32)
}

/// One parsed status event from the tailnet library.
public struct TailnetBackendSnapshot: Equatable, Sendable {
    public let phase: TailnetBackendPhase
    public let loginURL: TailnetLoginURL?
    public let selfNode: TailnetSelf?
    public let hasExpiredKey: Bool
    public let failure: TailnetFailure?

    public init(
        phase: TailnetBackendPhase,
        loginURL: TailnetLoginURL?,
        selfNode: TailnetSelf?,
        hasExpiredKey: Bool,
        failure: TailnetFailure?
    ) {
        self.phase = phase
        self.loginURL = loginURL
        self.selfNode = selfNode
        self.hasExpiredKey = hasExpiredKey
        self.failure = failure
    }
}

public enum TailnetSignedOutReason: Equatable, Sendable {
    case notSignedIn
    case keyExpired
}

/// The lifecycle of one Tailnet Node. Each case maps to one user action on the Host or the Client.
public enum TailnetNodeState: Equatable, Sendable {
    case stopped
    case starting
    case signedOut(TailnetSignedOutReason)
    case awaitingLogin(TailnetLoginURL)
    case awaitingApproval
    case running(TailnetSelf)
    case failed(TailnetFailure)

    /// Maps one library snapshot to a state. The function is total and pure.
    public static func project(_: TailnetBackendSnapshot) -> Self {
        fatalError("not implemented")
    }

    /// The route that a pairing QR advertises, or `nil` when the node does not run.
    public var pairingRoute: TailnetRoute? {
        fatalError("not implemented")
    }
}
