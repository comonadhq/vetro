import Foundation

public enum TailnetSessionRoute: Equatable, Sendable {
    case none
    case otherRoute
    case tailnet
}

public enum TailnetRouteTest: Equatable, Sendable {
    case untested
    case passed
    case failed(reason: String)
    case deniedByHost(reason: String)
}

/// The tailnet peer of one Host, as the last node status read saw it.
/// `isFresh` is false when that read is too old to show the current peer state.
public struct TailnetHostPeerReport: Equatable, Sendable {
    public let isOnline: Bool
    public let isFresh: Bool
    public let routeTest: TailnetRouteTest

    public init(isOnline: Bool, isFresh: Bool, routeTest: TailnetRouteTest) {
        self.isOnline = isOnline
        self.isFresh = isFresh
        self.routeTest = routeTest
    }
}

/// The facts that decide whether this Client can reach one paired Host over the tailnet.
/// `hostRoute` is `nil` for a Host paired with no tailnet route.
public struct TailnetReachInput: Equatable, Sendable {
    public let allowance: HostAllowance
    public let isRemoteAccessOn: Bool
    public let node: TailnetNodeState
    public let hostSignerLoginName: String?
    public let hostRoute: TailnetRoute?
    public let session: TailnetSessionRoute
    public let hostPeer: TailnetHostPeerReport?

    public init(
        allowance: HostAllowance,
        isRemoteAccessOn: Bool,
        node: TailnetNodeState,
        hostSignerLoginName: String?,
        hostRoute: TailnetRoute?,
        session: TailnetSessionRoute,
        hostPeer: TailnetHostPeerReport?
    ) {
        self.allowance = allowance
        self.isRemoteAccessOn = isRemoteAccessOn
        self.node = node
        self.hostSignerLoginName = hostSignerLoginName
        self.hostRoute = hostRoute
        self.session = session
        self.hostPeer = hostPeer
    }
}

public struct TailnetAccountMismatch: Equatable, Sendable {
    public let nodeLoginName: String
    public let nodeTailnet: String
    public let hostSignerLoginName: String?
    public let hostTailnet: String

    public init(nodeLoginName: String, nodeTailnet: String, hostSignerLoginName: String?, hostTailnet: String) {
        self.nodeLoginName = nodeLoginName
        self.nodeTailnet = nodeTailnet
        self.hostSignerLoginName = hostSignerLoginName
        self.hostTailnet = hostTailnet
    }
}

public enum TailnetReachFailure: Equatable, Sendable {
    case node(TailnetFailure)
    case route(reason: String)
}

/// How this Client reaches one paired Host over the tailnet. Each case leads to one next action.
public enum TailnetReach: Equatable, Sendable {
    case lanOnly
    case upgrade(RouteDenial)
    case turnOn
    case signIn
    case renew
    case finishSignIn(URL)
    case awaitingApproval
    case contactingTailscale
    case wrongAccount(TailnetAccountMismatch)
    case findingRoute
    case offline
    case ready
    case connected
    case failed(TailnetReachFailure)
}

public func reachHost(_ input: TailnetReachInput) -> TailnetReach {
    guard let hostRoute = input.hostRoute else {
        return .lanOnly
    }
    switch routeAccess(.tailnet(hostRoute), for: input.allowance) {
    case let .needsPersonal(denial):
        return .upgrade(denial)
    case .allowed:
        break
    }
    guard input.isRemoteAccessOn else {
        return .turnOn
    }
    switch input.node {
    case .stopped, .signedOut(.notSignedIn):
        return .signIn
    case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired):
        return .renew
    case let .awaitingLogin(url, reason: .notSignedIn):
        return .finishSignIn(url)
    case .awaitingApproval:
        return .awaitingApproval
    case .starting:
        return .contactingTailscale
    case let .failed(failure):
        return .failed(.node(failure))
    case let .running(node):
        return reachRunningNode(node, hostRoute: hostRoute, input: input)
    }
}

private func reachRunningNode(_ node: TailnetSelf, hostRoute: TailnetRoute, input: TailnetReachInput) -> TailnetReach {
    if input.session == .tailnet {
        return .connected
    }
    let mismatch = accountMismatch(of: node, hostRoute: hostRoute, hostSignerLoginName: input.hostSignerLoginName)
    guard let peer = input.hostPeer, peer.isFresh else {
        return mismatch.map(TailnetReach.wrongAccount) ?? .findingRoute
    }
    guard peer.isOnline else {
        return .offline
    }
    switch peer.routeTest {
    case .untested:
        return .findingRoute
    case .passed:
        return .ready
    case let .failed(reason):
        return .failed(.route(reason: reason))
    case let .deniedByHost(reason):
        return mismatch.map(TailnetReach.wrongAccount) ?? .failed(.route(reason: reason))
    }
}

private func accountMismatch(
    of node: TailnetSelf,
    hostRoute: TailnetRoute,
    hostSignerLoginName: String?
) -> TailnetAccountMismatch? {
    let signerMatches = hostSignerLoginName.map { $0 == node.account.loginName } ?? true
    guard signerMatches, hostRoute.domain.rawValue == node.account.magicDNSSuffix else {
        return TailnetAccountMismatch(
            nodeLoginName: node.account.loginName,
            nodeTailnet: node.account.magicDNSSuffix,
            hostSignerLoginName: hostSignerLoginName,
            hostTailnet: hostRoute.domain.rawValue
        )
    }
    return nil
}
