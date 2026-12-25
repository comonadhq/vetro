import Foundation
import TransportCore

public extension OrderedRouteProbe {
    private static let remoteDelay = Duration.milliseconds(150)

    /// Asks each address one time and selects the best one that answers. It opens no Session.
    /// An address wins only when it answered.
    static func firstAnswer(
        of routes: [TransportRoute],
        localLimit: Duration = .seconds(5),
        remoteLimit: Duration,
        now: ContinuousClock.Instant = .now,
        sleepUntil: @escaping Sleeper = { try await Task.sleep(until: $0) },
        isHostWideTerminal: @escaping @Sendable (NetworkAdapterError) -> Bool,
        ask: @escaping @Sendable (Int, ContinuousClock.Instant) async throws(NetworkAdapterError) -> Void
    ) async -> OrderedProbeOutcome<Void> {
        let schedule = routes.map { route in
            let startAt = route.isLocalNetwork ? now : now + remoteDelay
            let limit = route.isLocalNetwork ? localLimit : remoteLimit
            return ScheduledRouteProbe(route: route, startAt: startAt, deadline: startAt + limit)
        }
        return await preferred(
            schedule,
            sleepUntil: sleepUntil,
            isHostWideTerminal: isHostWideTerminal
        ) { item throws(NetworkAdapterError) in
            guard let index = routes.firstIndex(of: item.route) else {
                throw .connectionFailed("The address has no place in the search.")
            }
            try await ask(index, item.deadline)
        }
    }
}
