import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

final class LoopbackNetworkConcurrencyGate: Sendable {
    /// A Mac with 3 cores runs one socket test at a time, because more of them starve each other.
    static let shared = LoopbackNetworkConcurrencyGate(
        limit: min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 3))
    )

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var active = 0
        var waiters: [Waiter] = []
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func withPermit<R: Sendable>(_ operation: @Sendable () async throws -> R) async throws -> R {
        try await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if tryAcquireImmediately() {
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await suspendUntilPermitted(waiterID: waiterID)
        } onCancel: {
            cancelWaiter(id: waiterID)
        }
    }

    private func tryAcquireImmediately() -> Bool {
        state.withLock { current in
            guard current.active < limit else {
                return false
            }
            current.active += 1
            return true
        }
    }

    private func suspendUntilPermitted(waiterID: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            enum Action {
                case resume
                case cancel
                case queued
            }
            let action = state.withLock { current -> Action in
                if Task.isCancelled {
                    return .cancel
                }
                if current.active < limit {
                    current.active += 1
                    return .resume
                }
                current.waiters.append(Waiter(id: waiterID, continuation: continuation))
                return .queued
            }
            switch action {
            case .resume:
                continuation.resume()
            case .cancel:
                continuation.resume(throwing: CancellationError())
            case .queued:
                break
            }
        }
    }

    private func cancelWaiter(id: UUID) {
        let cancelled = state.withLock { current -> CheckedContinuation<Void, any Error>? in
            guard let index = current.waiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return current.waiters.remove(at: index).continuation
        }
        cancelled?.resume(throwing: CancellationError())
    }

    private func release() {
        let next = state.withLock { current -> CheckedContinuation<Void, any Error>? in
            if !current.waiters.isEmpty {
                return current.waiters.removeFirst().continuation
            }
            current.active = max(0, current.active - 1)
            return nil
        }
        next?.resume()
    }
}

func loopbackTCPConnection(toPort port: UInt16, noDelay: Bool = false) throws -> NWConnection {
    let endpoint = try NWEndpoint.hostPort(host: .ipv4(.loopback), port: #require(NWEndpoint.Port(rawValue: port)))
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = noDelay
    let parameters = NWParameters(tls: nil, tcp: tcp)
    parameters.requiredLocalEndpoint = freshEphemeralLocalEndpoint(toward: endpoint)
    return NWConnection(to: endpoint, using: parameters)
}

struct LoopbackNetworkTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool {
        true
    }

    func provideScope(
        for _: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil else {
            try await function()
            return
        }
        try await LoopbackNetworkConcurrencyGate.shared.withPermit(function)
    }
}

extension Trait where Self == LoopbackNetworkTrait {
    static var loopbackNetwork: Self {
        Self()
    }
}
