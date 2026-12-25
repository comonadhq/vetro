import Foundation
import TransportCore

public extension OrderedRouteProbe {
    private static let remoteDelay = Duration.milliseconds(150)

    /// Asks each address one time and selects the best one that answers. It opens no Session.
    /// The only remote address gets no question, because nothing can replace it.
    static func firstAnswer(
        of routes: [TransportRoute],
        localLimit: Duration = .seconds(5),
        remoteLimit: Duration,
        isHostWideTerminal: @escaping @Sendable (NetworkAdapterError) -> Bool,
        ask: @escaping @Sendable (Int, ContinuousClock.Instant) async throws(NetworkAdapterError) -> Void
    ) async -> OrderedProbeOutcome<Void> {
        let now = ContinuousClock.now
        let schedule = routes.map { route in
            let startAt = route.isLocalNetwork ? now : now + remoteDelay
            let limit = route.isLocalNetwork ? localLimit : remoteLimit
            return ScheduledRouteProbe(route: route, startAt: startAt, deadline: startAt + limit)
        }
        let hasOneRemote = routes.count { !$0.isLocalNetwork } == 1
        return await preferred(schedule, isHostWideTerminal: isHostWideTerminal) { item throws(NetworkAdapterError) in
            guard let index = routes.firstIndex(of: item.route), item.route.isLocalNetwork || !hasOneRemote else {
                return
            }
            try await ask(index, item.deadline)
        }
    }
}
