public enum FreeHostRole: Equatable, Sendable {
    case included
    case extra
}

public enum HostAllowance: Equatable, Sendable {
    case free(FreeHostRole)
    case personal
    case selfBuilt
}

public enum TransportRouteKind: Equatable, Sendable {
    case localNetwork
    case tailnet
    case cloudflareTunnel
}

public extension TransportRoute {
    var kind: TransportRouteKind {
        switch self {
        case .localNetwork:
            .localNetwork
        case .tailnet:
            .tailnet
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            .cloudflareTunnel
        }
    }
}

public enum RouteDenial: Equatable, Sendable {
    case extraHost
    case cloudflareTunnel
}

public enum RouteAccess: Equatable, Sendable {
    case allowed
    case needsPersonal(RouteDenial)
}

public func routeAccess(_ route: TransportRoute, for allowance: HostAllowance) -> RouteAccess {
    switch route.kind {
    case .localNetwork:
        .allowed
    case .tailnet:
        switch allowance {
        case .personal, .selfBuilt, .free(.included):
            .allowed
        case .free(.extra):
            .needsPersonal(.extraHost)
        }
    case .cloudflareTunnel:
        switch allowance {
        case .personal, .selfBuilt:
            .allowed
        case .free:
            .needsPersonal(.cloudflareTunnel)
        }
    }
}
