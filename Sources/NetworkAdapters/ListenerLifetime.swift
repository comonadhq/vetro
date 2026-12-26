import Foundation
import Network
import Synchronization

typealias ListenerStart = nonisolated(nonsending) @Sendable (
    NWListener,
    DispatchQueue
) async throws(NetworkAdapterError) -> UInt16

struct ListenerReleases: Sendable {
    private var last: Task<Void, Never>?

    mutating func cancel(_ listener: NWListener) {
        let earlier = last
        let end = cancelListener(listener)
        last = Task {
            await earlier?.value
            await end.value
        }
    }

    func waitUntilPortsAreFree() async {
        await last?.value
    }
}

func cancelListener(_ listener: NWListener, limitSeconds: TimeInterval = 2) -> Task<Void, Never> {
    guard let handlerOfTheStart = listener.stateUpdateHandler else {
        listener.cancel()
        return Task {}
    }
    let (end, signal) = AsyncStream<Void>.makeStream()
    listener.stateUpdateHandler = { state in
        handlerOfTheStart(state)
        if case .cancelled = state {
            signal.finish()
        }
    }
    listener.cancel()
    if case .cancelled = listener.state {
        signal.finish()
    }
    return Task {
        try? await runWithTimeout(seconds: limitSeconds) {
            for await _ in end {}
        }
        listener.stateUpdateHandler = nil
    }
}

nonisolated(nonsending) func startListenerAndAwaitPort(
    _ nwListener: NWListener,
    queue: DispatchQueue
) async throws(NetworkAdapterError) -> UInt16 {
    let phase = Mutex((isStarted: false, isCancelled: false))
    do {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
                let resumed = Mutex(false)
                phase.withLock { phase in
                    guard !phase.isCancelled else {
                        continuation.resume(throwing: NetworkAdapterError.listenerFailed("listener cancelled"))
                        return
                    }
                    nwListener.stateUpdateHandler = { state in
                        guard let outcome = listenerStateOutcome(state, port: nwListener.port?.rawValue) else {
                            return
                        }
                        let shouldResume = resumed.withLock { already in
                            guard !already else { return false }
                            already = true
                            return true
                        }
                        guard shouldResume else { return }
                        continuation.resume(with: outcome)
                    }
                    nwListener.start(queue: queue)
                    phase.isStarted = true
                }
            }
        } onCancel: {
            phase.withLock { phase in
                phase.isCancelled = true
                if phase.isStarted {
                    nwListener.cancel()
                }
            }
        }
    } catch let adapterError as NetworkAdapterError {
        throw adapterError
    } catch {
        throw .listenerFailed(error.localizedDescription)
    }
}

private func listenerStateOutcome(
    _ state: NWListener.State,
    port: UInt16?
) -> Result<UInt16, NetworkAdapterError>? {
    switch state {
    case .ready:
        if let port, port > 0 {
            .success(port)
        } else {
            .failure(.listenerFailed("listener became ready without a bound port"))
        }
    case let .failed(error):
        .failure(.listenerFailed(error.localizedDescription))
    case .cancelled:
        .failure(.listenerFailed("listener cancelled"))
    case .setup, .waiting:
        nil
    @unknown default:
        nil
    }
}
