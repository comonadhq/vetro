import Foundation
import Synchronization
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
        ) { index, item throws(NetworkAdapterError) in
            try await ask(index, item.deadline)
        }
    }
}

struct AnsweringAddresses {
    let indices: [Int]
    let failures: [RouteDiagnosticStatus]
}

extension OrderedRouteProbe {
    static func answers(
        of routes: [TransportRoute],
        limit: Duration,
        ask: @escaping @Sendable (Int) async -> RouteDiagnosticStatus
    ) async -> AnsweringAddresses {
        let failed = Mutex<[Int: RouteDiagnosticStatus]>([:])
        let outcome = await firstAnswer(
            of: routes,
            localLimit: limit,
            remoteLimit: limit,
            isHostWideTerminal: defaultHostWideTerminal
        ) { index, _ throws(NetworkAdapterError) in
            let status = await ask(index)
            guard !status.isAnswerOfTheMac else {
                return
            }
            failed.withLock { $0[index] = status }
            throw .connectionFailed("The address gave no answer.")
        }
        let failures = failed.withLock { $0 }.sorted { $0.key < $1.key }.map(\.value)
        guard case let .selected(index, _, remainingIndices) = outcome else {
            return AnsweringAddresses(indices: [], failures: failures)
        }
        return AnsweringAddresses(indices: [index] + remainingIndices, failures: failures)
    }
}
