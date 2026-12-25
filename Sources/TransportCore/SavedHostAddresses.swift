import CoreProtocol

/// The addresses that a Client keeps for one paired Host.
public struct SavedHostAddresses: Equatable, Sendable {
    static let maxOtherLocalRoutes = 2

    public let routes: [TransportRoute]
    public let tailscaleNode: HostTailscaleNode?

    public init(routes: [TransportRoute], tailscaleNode: HostTailscaleNode?) {
        self.routes = routes
        self.tailscaleNode = tailscaleNode
    }

    /// Adds each listed address and removes each address that the owner does not use any more.
    /// One wrong address refuses the whole list. The route of the Session, a typed route and a paused kind stay.
    /// A local address belongs to a network, so only a local Session with a new one changes them.
    public func updated(
        with list: HostAddressList,
        sessionRoute: TransportRoute?,
        typedRoute: TransportRoute?
    ) throws(TransportError) -> Self {
        let listed = try list.addresses.map { address throws(TransportError) in
            try TransportRoute.parse(address)
        }
        let used = routes.filter { $0 == sessionRoute }
        let typed = routes.filter { $0 == typedRoute && !$0.kindThatCanPause.isEmpty }
        let paused = routes.filter { !list.pausedKinds.isDisjoint(with: $0.kindThatCanPause) }
        let listedLocal = listed.filter(\.isLocalNetwork)
        let local = sessionRoute?.isLocalNetwork == true && !listedLocal.isEmpty
            ? localRoutes(used: used, listed: listedLocal, typed: typed)
            : routes.filter(\.isLocalNetwork)
        let remote = (used + listed + typed + paused).filter { !$0.isLocalNetwork }
        let ordered = (local + remote.sorted { $0.priorityRank < $1.priorityRank }).unique
        let kept = (used + typed + ordered).unique.prefix(HostAddressList.maxAddresses)
        guard !kept.isEmpty else {
            return self
        }
        let next = ordered.filter(kept.contains)
        return try Self(routes: next, tailscaleNode: node(for: next.first(where: \.isTailscale), in: list))
    }

    private func localRoutes(
        used: [TransportRoute],
        listed: [TransportRoute],
        typed: [TransportRoute]
    ) -> [TransportRoute] {
        let listedHosts = listed.map(\.localHost)
        let others = (used + typed + routes).unique.filter { route in
            route.isLocalNetwork && !listed.contains(route)
                && (typed.contains(route) || !listedHosts.contains(route.localHost))
        }
        return used.filter(\.isLocalNetwork) + listed + others.prefix(Self.maxOtherLocalRoutes)
    }

    private func node(
        for route: TransportRoute?,
        in list: HostAddressList
    ) throws(TransportError) -> HostTailscaleNode? {
        guard let route else {
            return nil
        }
        guard let listedNode = list.tailscaleNode else {
            return routes.contains(route) ? tailscaleNode : nil
        }
        guard (try? TailnetStableNodeID(validating: listedNode.stableNodeID)) != nil else {
            throw .invalidEndpoint("the Tailscale node of the list is wrong")
        }
        return listedNode
    }
}

public extension TransportRoute {
    var isLocalNetwork: Bool {
        if case .localNetwork = self { true } else { false }
    }

    var isTailscale: Bool {
        if case .tailnet = self { true } else { false }
    }

    /// The kind that stays saved while the Host has no address of this kind. A temporary tunnel has none.
    var kindThatCanPause: HostAddressKinds {
        switch self {
        case .localNetwork: .localNetwork
        case .tailnet: .tailscale
        case .cloudflareNamedTunnel: .tunnel
        case .cloudflareQuickTunnel: []
        }
    }
}

public extension [TransportRoute] {
    /// The order for one question after the other: the newest local address, the remote ones, the other local ones.
    var inDialOrder: Self {
        let local = filter(\.isLocalNetwork)
        return local.prefix(1) + filter { !$0.isLocalNetwork } + local.dropFirst()
    }
}

private extension TransportRoute {
    var localHost: String? {
        if case let .localNetwork(host, _) = self { host } else { nil }
    }
}

private extension Array where Element: Hashable {
    var unique: Self {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
