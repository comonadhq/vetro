import Foundation

public struct FailoverAttempt: Equatable, Sendable {
    public let route: TransportRoute
    public let delayBeforeAttemptMs: UInt64
    public let cycleNumber: Int

    public init(route: TransportRoute, delayBeforeAttemptMs: UInt64, cycleNumber: Int) {
        self.route = route
        self.delayBeforeAttemptMs = delayBeforeAttemptMs
        self.cycleNumber = cycleNumber
    }
}

public struct FailoverCycle: Equatable, Sendable {
    public let cycleNumber: Int
    public let cycleDelayMs: UInt64
    public let attempts: [FailoverAttempt]

    public init(cycleNumber: Int, cycleDelayMs: UInt64, attempts: [FailoverAttempt]) {
        self.cycleNumber = cycleNumber
        self.cycleDelayMs = cycleDelayMs
        self.attempts = attempts
    }
}

public struct FailoverPlanner: Equatable, Sendable {
    public let orderedRoutes: [TransportRoute]
    public let baseBackoffMs: UInt64
    public let maxBackoffMs: UInt64
    public let maxCycles: Int

    private var routeIndex = 0
    private var completedCycles = 0

    public init(
        routes: [TransportRoute],
        allowRemote: Bool = true,
        baseBackoffMs: UInt64 = 500,
        maxBackoffMs: UInt64 = 15000,
        maxCycles: Int = 5
    ) throws(TransportError) {
        let eligible = Self.filterRoutes(routes, allowRemote: allowRemote)
        let deduplicated = Self.deduplicateAndSort(eligible)
        guard !deduplicated.isEmpty else {
            throw .noAvailableRoutes
        }
        orderedRoutes = deduplicated
        self.baseBackoffMs = max(50, baseBackoffMs)
        self.maxBackoffMs = max(self.baseBackoffMs, maxBackoffMs)
        self.maxCycles = max(1, maxCycles)
    }

    public static func filterRoutes(_ routes: [TransportRoute], allowRemote: Bool) -> [TransportRoute] {
        if allowRemote {
            return routes
        }
        return routes.filter { route in
            switch route {
            case .localNetwork:
                true
            case .tailscaleDirect, .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                false
            }
        }
    }

    public func filtered(allowRemote: Bool) throws(TransportError) -> FailoverPlanner {
        try FailoverPlanner(
            routes: orderedRoutes,
            allowRemote: allowRemote,
            baseBackoffMs: baseBackoffMs,
            maxBackoffMs: maxBackoffMs,
            maxCycles: maxCycles
        )
    }

    public mutating func nextAttempt() throws(TransportError) -> FailoverAttempt {
        guard completedCycles < maxCycles else {
            throw .retriesExhausted
        }
        let route = orderedRoutes[routeIndex]
        let delayMs: UInt64 = if completedCycles == 0, routeIndex == 0 {
            0
        } else if routeIndex > 0 {
            150
        } else {
            cappedExponentialBackoff(cycle: completedCycles)
        }

        let attempt = FailoverAttempt(route: route, delayBeforeAttemptMs: delayMs, cycleNumber: completedCycles)
        routeIndex += 1
        if routeIndex >= orderedRoutes.count {
            routeIndex = 0
            completedCycles += 1
        }
        return attempt
    }

    public mutating func nextCycle() throws(TransportError) -> FailoverCycle {
        guard completedCycles < maxCycles else {
            throw .retriesExhausted
        }
        if routeIndex != 0 {
            routeIndex = 0
            completedCycles += 1
            guard completedCycles < maxCycles else {
                throw .retriesExhausted
            }
        }
        var attempts: [FailoverAttempt] = []
        attempts.reserveCapacity(orderedRoutes.count)
        let cycleNumber = completedCycles
        for _ in 0 ..< orderedRoutes.count {
            try attempts.append(nextAttempt())
        }
        let cycleDelayMs = attempts.first?.delayBeforeAttemptMs ?? 0
        return FailoverCycle(cycleNumber: cycleNumber, cycleDelayMs: cycleDelayMs, attempts: attempts)
    }

    public mutating func resetForNetworkChange() {
        routeIndex = 0
        completedCycles = 0
    }

    private func cappedExponentialBackoff(cycle: Int) -> UInt64 {
        let shift = min(cycle - 1, 10)
        let multiplier = UInt64(1) << shift
        let (product, overflow) = baseBackoffMs.multipliedReportingOverflow(by: multiplier)
        if overflow {
            return maxBackoffMs
        }
        return min(maxBackoffMs, product)
    }

    private static func deduplicateAndSort(_ routes: [TransportRoute]) -> [TransportRoute] {
        var seen: Set<TransportRoute> = []
        var unique: [TransportRoute] = []
        for route in routes where seen.insert(route).inserted {
            unique.append(route)
        }
        return unique.sorted { lhs, rhs in
            if lhs.priorityRank != rhs.priorityRank {
                return lhs.priorityRank < rhs.priorityRank
            }
            return lhs.canonicalString < rhs.canonicalString
        }
    }
}
