import CryptoNoise
import Foundation
import TransportCore

struct ProbeAttemptOutcome: Sendable {
    let status: RouteDiagnosticStatus
    let settlesRoute: Bool
}

private enum StaggeredProbeEvent: Sendable {
    case probeFinished(ProbeAttemptOutcome)
    case launchNext(Int)
    case entitlementChecked(index: Int, access: RouteAccess)
}

struct StaggeredProbeRunner {
    let target: ResolvedDialTarget
    let hostPublicKey: NoisePublicKey
    let hostAllowance: @Sendable () async -> HostAllowance
    let deadline: ContinuousClock.Instant
    let maxStagger: TimeInterval
    let probeAttempt: @Sendable (String, UInt16, NoisePublicKey, TimeInterval) async -> ProbeAttemptOutcome

    private let stream: AsyncStream<StaggeredProbeEvent>
    private let continuation: AsyncStream<StaggeredProbeEvent>.Continuation
    private var nextIndex = 0
    private var pendingAuthIndex: Int?
    private var inFlightCount = 0
    private var lastUnreachable: RouteDiagnosticStatus?
    private var activeTasks: [Task<Void, Never>] = []
    private var authTask: Task<Void, Never>?
    private var staggerTask: Task<Void, Never>?

    init(
        target: ResolvedDialTarget,
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        deadline: ContinuousClock.Instant,
        maxStagger: TimeInterval,
        probeAttempt: @escaping @Sendable (String, UInt16, NoisePublicKey, TimeInterval) async -> ProbeAttemptOutcome
    ) {
        self.target = target
        self.hostPublicKey = hostPublicKey
        self.hostAllowance = hostAllowance
        self.deadline = deadline
        self.maxStagger = maxStagger
        self.probeAttempt = probeAttempt
        let pair = AsyncStream<StaggeredProbeEvent>.makeStream()
        stream = pair.stream
        continuation = pair.continuation
    }

    mutating func run() async -> RouteDiagnosticStatus {
        defer { cancelPendingAsync() }
        if let immediate = requestLaunchNextHost() {
            return immediate
        }
        for await event in stream {
            if let settled = handle(event) {
                return settled
            }
        }
        return lastUnreachable ?? .unreachable(.timedOut)
    }

    private mutating func handle(_ event: StaggeredProbeEvent) -> RouteDiagnosticStatus? {
        switch event {
        case let .launchNext(expectedIndex):
            guard expectedIndex == nextIndex else {
                return nil
            }
            return requestLaunchNextHost()
        case let .entitlementChecked(index, access):
            guard pendingAuthIndex == index, nextIndex == index else {
                return nil
            }
            pendingAuthIndex = nil
            authTask = nil
            switch access {
            case .allowed:
                return startHostProbe(at: index)
            case let .needsPersonal(denial):
                return ConnectionCheckEngine.tierRestrictedStatus(for: denial)
            }
        case let .probeFinished(outcome):
            inFlightCount -= 1
            if outcome.settlesRoute {
                return outcome.status
            }
            lastUnreachable = outcome.status
            guard inFlightCount == 0 else {
                return nil
            }
            if pendingAuthIndex != nil {
                return nil
            }
            if nextIndex < target.dialHosts.count {
                return requestLaunchNextHost()
            }
            return outcome.status
        }
    }

    private mutating func requestLaunchNextHost() -> RouteDiagnosticStatus? {
        guard nextIndex < target.dialHosts.count, pendingAuthIndex == nil else {
            return nil
        }
        if Task.isCancelled {
            return .unreachable(.connectionClosedBeforeHandshake)
        }
        if case .tailnet = target.effectiveRoute {
            let expectedIndex = nextIndex
            pendingAuthIndex = expectedIndex
            let allowance = hostAllowance
            let route = target.effectiveRoute
            let eventSink = continuation
            authTask = Task {
                let access = await routeAccess(route, for: allowance())
                if !Task.isCancelled {
                    eventSink.yield(.entitlementChecked(index: expectedIndex, access: access))
                }
            }
            return nil
        }
        return startHostProbe(at: nextIndex)
    }

    private mutating func startHostProbe(at index: Int) -> RouteDiagnosticStatus? {
        if Task.isCancelled {
            return .unreachable(.connectionClosedBeforeHandshake)
        }
        let remaining = remainingSeconds()
        guard remaining > 0 else {
            return lastUnreachable ?? .unreachable(.timedOut)
        }
        let host = target.dialHosts[index]
        nextIndex = index + 1
        inFlightCount += 1
        let probe = probeAttempt
        let port = target.port
        let key = hostPublicKey
        let eventSink = continuation
        activeTasks.append(Task {
            let outcome = await probe(host, port, key, remaining)
            eventSink.yield(.probeFinished(outcome))
        })
        scheduleStagger(remaining: remaining)
        return nil
    }

    private mutating func scheduleStagger(remaining: TimeInterval) {
        if let previous = staggerTask {
            DispatchQueue.global(qos: .utility).async { previous.cancel() }
            staggerTask = nil
        }
        guard nextIndex < target.dialHosts.count else {
            return
        }
        let expectedIndex = nextIndex
        let remainingSlices = Double(target.dialHosts.count - nextIndex + 1)
        let staggerSeconds = min(maxStagger, max(0.01, remaining / remainingSlices))
        let eventSink = continuation
        staggerTask = Task {
            do {
                try await Task.sleep(for: .seconds(staggerSeconds))
                eventSink.yield(.launchNext(expectedIndex))
            } catch {}
        }
    }

    private func remainingSeconds() -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    private func cancelPendingAsync() {
        continuation.finish()
        let queue = DispatchQueue.global(qos: .utility)
        if let pendingAuth = authTask {
            queue.async { pendingAuth.cancel() }
        }
        if let pendingStagger = staggerTask {
            queue.async { pendingStagger.cancel() }
        }
        for task in activeTasks {
            queue.async { task.cancel() }
        }
    }
}
