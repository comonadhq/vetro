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
    public typealias Sleeper = @Sendable (ContinuousClock.Instant) async throws -> Void

    public static let defaultHoldBack = Duration.milliseconds(400)

    /// Asks each route and selects the best one that answers. A better route holds back the others only for `holdBack`.
    public static func preferred<Value: Sendable>(
        _ schedule: [ScheduledRouteProbe],
        holdBack: Duration = defaultHoldBack,
        sleepUntil: @escaping Sleeper = { try await Task.sleep(until: $0) },
        isHostWideTerminal: @escaping @Sendable (NetworkAdapterError) -> Bool = defaultHostWideTerminal,
        probe: @escaping @Sendable (Int, ScheduledRouteProbe) async throws(NetworkAdapterError) -> Value
    ) async -> OrderedProbeOutcome<Value> {
        guard !schedule.isEmpty else {
            return .exhausted(lastError: nil)
        }
        if Task.isCancelled {
            return .cancelled
        }

        return await withTaskGroup(of: (Int, ProbeChildOutcome<Value>?).self) { group in
            for (index, item) in schedule.enumerated() {
                group.addTask {
                    await runScheduledChild(
                        index: index,
                        item: item,
                        sleepUntil: sleepUntil,
                        isHostWideTerminal: isHostWideTerminal,
                        probe: probe
                    )
                }
                group.addTask {
                    try? await sleepUntil(item.startAt + holdBack)
                    return (index, nil)
                }
            }

            var collector = PriorityProbeCollector<Value>(count: schedule.count)
            while let (index, childOutcome) = await group.next() {
                let settled = childOutcome.map { collector.record(index: index, outcome: $0) }
                    ?? collector.endHoldBack(ofIndex: index)
                if let settled {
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
    sleepUntil: OrderedRouteProbe.Sleeper,
    isHostWideTerminal: @Sendable (NetworkAdapterError) -> Bool,
    probe: @Sendable (Int, ScheduledRouteProbe) async throws(NetworkAdapterError) -> Value
) async -> (Int, ProbeChildOutcome<Value>?) {
    do {
        try await sleepUntil(item.startAt)
    } catch {
        return (index, .cancelled)
    }
    if Task.isCancelled {
        return (index, .cancelled)
    }
    do throws(NetworkAdapterError) {
        let value = try await probe(index, item)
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
    private var silentIndices: Set<Int> = []

    init(count: Int) {
        self.count = count
    }

    mutating func record(
        index: Int,
        outcome: ProbeChildOutcome<Value>
    ) -> OrderedProbeOutcome<Value>? {
        outcomes[index] = outcome
        return settled
    }

    mutating func endHoldBack(ofIndex index: Int) -> OrderedProbeOutcome<Value>? {
        silentIndices.insert(index)
        return settled
    }

    private var settled: OrderedProbeOutcome<Value>? {
        for index in 0 ..< count {
            switch outcomes[index] {
            case let .succeeded(value):
                let open = (Array((index + 1) ..< count) + Array(0 ..< index)).filter { !hasFailed($0) }
                return .selected(
                    index: index,
                    value: value,
                    remainingIndices: open
                )
            case let .terminal(error):
                return .terminal(error)
            case .failed, .cancelled:
                continue
            case nil:
                guard silentIndices.contains(index) else {
                    return nil
                }
            }
        }
        return outcomes.count == count ? .exhausted(lastError: lastError) : nil
    }

    private func hasFailed(_ index: Int) -> Bool {
        if case .failed = outcomes[index] { true } else { false }
    }

    private var lastError: NetworkAdapterError? {
        (0 ..< count).reversed().lazy.compactMap { index in
            if case let .failed(error) = outcomes[index] { error } else { nil }
        }.first
    }

    func finalize(wasCancelled: Bool) -> OrderedProbeOutcome<Value> {
        wasCancelled ? .cancelled : .exhausted(lastError: lastError)
    }
}
