import Foundation

/// The backend state that the Tailnet Node library reports, parsed at the driver edge.
public enum TailnetBackendState: Equatable, Sendable {
    case noState
    case needsLogin
    case needsMachineAuth
    case stopped
    case starting
    case running
}

/// The Tailscale user who signed the node in, and the tailnet that the node joined.
public struct TailnetAccount: Equatable, Sendable {
    public let loginName: String
    public let tailnetName: String
    public let magicDNSSuffix: String

    public init(loginName: String, tailnetName: String, magicDNSSuffix: String) {
        self.loginName = loginName
        self.tailnetName = tailnetName
        self.magicDNSSuffix = magicDNSSuffix
    }
}

/// The identity of the Tailnet Node on this device while it runs.
/// The node name is the name that Tailscale gives back. `keyExpiry` is `nil` when key expiry is off.
public struct TailnetSelf: Equatable, Sendable {
    public let stableNodeID: TailnetStableNodeID
    public let nodeName: TailnetNodeName
    public let account: TailnetAccount
    public let addresses: [String]
    public let keyExpiry: Date?

    public init(
        stableNodeID: TailnetStableNodeID,
        nodeName: TailnetNodeName,
        account: TailnetAccount,
        addresses: [String],
        keyExpiry: Date?
    ) {
        self.stableNodeID = stableNodeID
        self.nodeName = nodeName
        self.account = account
        self.addresses = addresses
        self.keyExpiry = keyExpiry
    }
}

public enum TailnetFailure: Equatable, Sendable {
    case controlUnreachable
    case stateUnreadable
    case library(code: Int32)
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
    case awaitingLogin(URL, reason: TailnetSignedOutReason)
    case awaitingApproval
    case running(TailnetSelf)
    case failed(TailnetFailure)
}

public extension TailnetNodeState {
    func expiredWhenSignInIsStored(_ hasStoredSignIn: Bool) -> TailnetNodeState {
        guard hasStoredSignIn else {
            return self
        }
        switch self {
        case .signedOut:
            return .signedOut(.keyExpired)
        case let .awaitingLogin(signInURL, _):
            return .awaitingLogin(signInURL, reason: .keyExpired)
        case .stopped, .starting, .awaitingApproval, .running, .failed:
            return self
        }
    }
}

public enum TailnetClientTier: Equatable, Sendable {
    case free
    case personal
}

public enum TailnetAppPresence: Equatable, Sendable {
    case foreground
    case background
}

public struct TailnetClientContext: Equatable, Sendable {
    public let tier: TailnetClientTier
    public let presence: TailnetAppPresence

    public init(tier: TailnetClientTier, presence: TailnetAppPresence) {
        self.tier = tier
        self.presence = presence
    }
}

public enum TailnetNodeCommand: Equatable, Sendable {
    case run
    case stop
}

public func clientNodeCommand(_ context: TailnetClientContext) -> TailnetNodeCommand {
    switch (context.tier, context.presence) {
    case (.personal, .foreground):
        .run
    case (.personal, .background), (.free, _):
        .stop
    }
}
