public enum FreeHostRole: Equatable, Sendable {
    case included
    case extra
}

public enum HostAllowance: Equatable, Sendable {
    case free(FreeHostRole)
    case personal
    case selfBuilt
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
    switch route {
    case .localNetwork:
        .allowed
    case .tailnet:
        switch allowance {
        case .personal, .selfBuilt, .free(.included):
            .allowed
        case .free(.extra):
            .needsPersonal(.extraHost)
        }
    case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
        switch allowance {
        case .personal, .selfBuilt:
            .allowed
        case .free:
            .needsPersonal(.cloudflareTunnel)
        }
    }
}
