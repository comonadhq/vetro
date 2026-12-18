import Foundation
import TransportCore

public struct ScheduledRouteProbe: Sendable {
    public let route: TransportRoute
    public let startAt: ContinuousClock.Instant
    public let deadline: ContinuousClock.Instant

    public init(
        route: TransportRoute,
        startAt: ContinuousClock.Instant,
        deadline: ContinuousClock.Instant
    ) {
        self.route = route
        self.startAt = startAt
        self.deadline = deadline
    }

    public static func schedule(
        for cycle: FailoverCycle,
        now: ContinuousClock.Instant = .now,
        staggerOverride: Duration? = nil,
        perRouteTimeout: Duration = .seconds(5)
    ) -> [Self] {
        var cumulativeDelay = Duration.zero
        return cycle.attempts.enumerated().map { index, attempt in
            if index > 0 {
                let stepDelay = staggerOverride ?? .milliseconds(Int64(attempt.delayBeforeAttemptMs))
                cumulativeDelay += stepDelay
            }
            let startAt = now + cumulativeDelay
            return Self(
                route: attempt.route,
                startAt: startAt,
                deadline: startAt + perRouteTimeout
            )
        }
    }
}

public enum OrderedProbeOutcome<Value: Sendable>: Sendable {
    case selected(index: Int, value: Value, remainingIndices: [Int])
    case terminal(NetworkAdapterError)
    case exhausted(lastError: NetworkAdapterError?)
    case cancelled
}

public enum OrderedRouteProbe {
    public static func preferred<Value: Sendable>(
        _ schedule: [ScheduledRouteProbe],
        isHostWideTerminal: @escaping @Sendable (NetworkAdapterError) -> Bool = defaultHostWideTerminal,
        probe: @escaping @Sendable (ScheduledRouteProbe) async throws(NetworkAdapterError) -> Value
    ) async -> OrderedProbeOutcome<Value> {
        guard !schedule.isEmpty else {
            return .exhausted(lastError: nil)
        }
        if Task.isCancelled {
            return .cancelled
        }

        return await withTaskGroup(of: (Int, ProbeChildOutcome<Value>).self) { group in
            for (index, item) in schedule.enumerated() {
                group.addTask {
                    await runScheduledChild(
                        index: index,
                        item: item,
                        isHostWideTerminal: isHostWideTerminal,
                        probe: probe
                    )
                }
            }

            var collector = PriorityProbeCollector<Value>(count: schedule.count)
            while let (index, childOutcome) = await group.next() {
                if let settled = collector.record(index: index, outcome: childOutcome) {
                    group.cancelAll()
                    while await group.next() != nil {}
                    return settled
                }
            }
            return collector.finalize(wasCancelled: Task.isCancelled)
        }
    }

    public static func defaultHostWideTerminal(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .hostBusy, .unauthorizedPeer, .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain, .powerActionCancelledByCaller,
             .protocolViolation(.unsupportedProtocolVersion):
            true
        case .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .pairingNotActive,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .manualVerificationDenied,
             .peerPersistenceFailed,
             .tailscaleLocalAPIUnavailable,
             .tailscalePeerDenied,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .quickTunnelApprovalDenied,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
             .unverifiedHandshakeRejection,
             .noise,
             .protocolViolation:
            false
        }
    }
}

private enum ProbeChildOutcome<Value: Sendable>: Sendable {
    case succeeded(Value)
    case terminal(NetworkAdapterError)
    case failed(NetworkAdapterError)
    case cancelled
}

private func runScheduledChild<Value: Sendable>(
    index: Int,
    item: ScheduledRouteProbe,
    isHostWideTerminal: @Sendable (NetworkAdapterError) -> Bool,
    probe: @Sendable (ScheduledRouteProbe) async throws(NetworkAdapterError) -> Value
) async -> (Int, ProbeChildOutcome<Value>) {
    let waitDuration = item.startAt - ContinuousClock.now
    if waitDuration > .zero {
        do {
            try await Task.sleep(for: waitDuration)
        } catch {
            return (index, .cancelled)
        }
    }
    if Task.isCancelled {
        return (index, .cancelled)
    }
    do throws(NetworkAdapterError) {
        let value = try await probe(item)
        if Task.isCancelled {
            return (index, .cancelled)
        }
        return (index, .succeeded(value))
    } catch {
        if Task.isCancelled {
            return (index, .cancelled)
        }
        if isHostWideTerminal(error) {
            return (index, .terminal(error))
        }
        return (index, .failed(error))
    }
}

private struct PriorityProbeCollector<Value: Sendable> {
    let count: Int
    private var outcomes: [Int: ProbeChildOutcome<Value>] = [:]
    private var nextPriority = 0
    private var lastError: NetworkAdapterError?

    init(count: Int) {
        self.count = count
    }

    mutating func record(
        index: Int,
        outcome: ProbeChildOutcome<Value>
    ) -> OrderedProbeOutcome<Value>? {
        outcomes[index] = outcome
        return advance()
    }

    private mutating func advance() -> OrderedProbeOutcome<Value>? {
        while nextPriority < count, let current = outcomes[nextPriority] {
            switch current {
            case let .succeeded(value):
                let remaining = Array((nextPriority + 1) ..< count)
                return .selected(index: nextPriority, value: value, remainingIndices: remaining)
            case let .terminal(error):
                return .terminal(error)
            case let .failed(error):
                lastError = error
                nextPriority += 1
            case .cancelled:
                nextPriority += 1
            }
        }
        if nextPriority >= count {
            return .exhausted(lastError: lastError)
        }
        return nil
    }

    func finalize(wasCancelled: Bool) -> OrderedProbeOutcome<Value> {
        if wasCancelled {
            return .cancelled
        }
        return .exhausted(lastError: lastError)
    }
}
