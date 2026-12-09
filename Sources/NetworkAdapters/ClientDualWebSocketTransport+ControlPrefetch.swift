import CoreProtocol
import CryptoNoise
import Foundation

enum FirstControlReadOutcome: Sendable {
    case binary(Data)
    case failed(NetworkAdapterError)
}

actor FirstControlReadBox {
    private let controlSession: TransportSession
    private var outcome: FirstControlReadOutcome?
    private var authenticatedTermination: NetworkAdapterError?
    private var terminationCallback: (@Sendable () -> Void)?
    private var readTask: Task<Void, Never>?
    private var waiters: [UUID: CheckedContinuation<FirstControlReadOutcome, Never>] = [:]
    private var cancelledWaiterIDs: Set<UUID> = []
    private var consumed = false

    init(controlSession: TransportSession) {
        self.controlSession = controlSession
    }

    func start(on controlWS: URLSessionWebSocketTask, delegate: DualWebSocketSessionDelegate) {
        guard readTask == nil else {
            return
        }
        readTask = Task { [weak self] in
            let result = await Self.readFirstMessage(on: controlWS, delegate: delegate)
            await self?.finish(with: result)
        }
    }

    func registerTerminationCallback(_ callback: @escaping @Sendable () -> Void) {
        if authenticatedTermination != nil {
            callback()
            return
        }
        terminationCallback = callback
    }

    func clearTerminationCallback() {
        terminationCallback = nil
    }

    func cancel() {
        terminationCallback = nil
        readTask?.cancel()
        readTask = nil
        if outcome == nil {
            finish(with: .failed(.connectionClosed))
        }
    }

    func awaitAuthenticatedTermination(until deadline: ContinuousClock.Instant) async -> NetworkAdapterError? {
        if let authenticatedTermination {
            return authenticatedTermination
        }
        if outcome != nil {
            return nil
        }
        guard !Task.isCancelled, deadline > ContinuousClock.now else {
            return nil
        }
        _ = await awaitOutcome(until: deadline)
        return authenticatedTermination
    }

    func cachedAuthenticatedTermination() -> NetworkAdapterError? {
        authenticatedTermination
    }

    func consumeFirstMessage() async throws(NetworkAdapterError) -> Data {
        guard !consumed else {
            throw .connectionClosed
        }
        consumed = true
        let resolved: FirstControlReadOutcome = if let outcome {
            outcome
        } else {
            await awaitOutcome(until: nil)
        }
        switch resolved {
        case let .binary(data):
            return data
        case let .failed(error):
            throw error
        }
    }

    private func awaitOutcome(until deadline: ContinuousClock.Instant?) async -> FirstControlReadOutcome {
        if let outcome {
            return outcome
        }
        let waiterID = UUID()
        let timer: Task<Void, Never>? = deadline.map { target in
            Task {
                do {
                    try await Task.sleep(until: target, clock: .continuous)
                } catch {
                    return
                }
                self.cancelWaiter(waiterID, fallback: .requestTimedOut)
            }
        }
        defer {
            timer?.cancel()
            cancelledWaiterIDs.remove(waiterID)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                registerWaiter(waiterID, continuation: continuation)
            }
        } onCancel: {
            timer?.cancel()
            Task {
                await self.cancelWaiter(waiterID, fallback: .connectionClosed)
            }
        }
    }

    private func registerWaiter(
        _ id: UUID,
        continuation: CheckedContinuation<FirstControlReadOutcome, Never>
    ) {
        if let outcome {
            continuation.resume(returning: outcome)
        } else if Task.isCancelled || cancelledWaiterIDs.remove(id) != nil {
            continuation.resume(returning: .failed(.connectionClosed))
        } else {
            waiters[id] = continuation
        }
    }

    private func cancelWaiter(_ id: UUID, fallback: NetworkAdapterError) {
        if let continuation = waiters.removeValue(forKey: id) {
            continuation.resume(returning: outcome ?? .failed(fallback))
        } else if outcome == nil {
            cancelledWaiterIDs.insert(id)
        }
    }

    private func finish(with result: FirstControlReadOutcome) {
        guard outcome == nil else {
            return
        }
        outcome = result
        readTask = nil
        if case let .binary(ciphertext) = result {
            authenticatedTermination = Self.extractAuthenticatedTermination(
                from: ciphertext,
                controlSession: controlSession
            )
        }
        let callback = terminationCallback
        terminationCallback = nil
        if authenticatedTermination != nil {
            callback?()
        }
        let pending = waiters
        waiters.removeAll()
        for continuation in pending.values {
            continuation.resume(returning: result)
        }
    }

    private static func readFirstMessage(
        on task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate
    ) async -> FirstControlReadOutcome {
        do {
            let message = try await task.receive()
            switch message {
            case let .data(data):
                return .binary(data)
            case .string:
                return .failed(.invalidHandshakeHeader)
            @unknown default:
                return .failed(.invalidHandshakeHeader)
            }
        } catch let error as NetworkAdapterError {
            return .failed(sessionDelegate.mapTransportFailure(for: task, fallback: error))
        } catch {
            return .failed(sessionDelegate.mapTransportFailure(for: task, fallback: .connectionClosed))
        }
    }

    private static func extractAuthenticatedTermination(
        from ciphertext: Data,
        controlSession: TransportSession
    ) -> NetworkAdapterError? {
        if let response = try? HandshakeFinalResponse.decode(ciphertext),
           case let .authenticatedRejection(encryptedCode) = response {
            var session = controlSession
            if let code = try? decodeServerAuthenticatedRejection(encryptedCode, transport: &session) {
                return NetworkAdapterError.from(rejectionCode: code)
            }
        }
        var session = controlSession
        if let plaintext = try? session.decrypt(ciphertext),
           let frame = try? WireFrame.decode(plaintext),
           frame.channel == .control,
           let message = try? ControlMessage.decode(frame.payload),
           case .revokeSession = message {
            return .unauthorizedPeer
        }
        return nil
    }
}

extension ClientDualWebSocketTransport {
    func isHandshakeCurrent(_ generation: UUID) -> Bool {
        sessionGeneration == generation && activeDialGeneration == generation && !isClosing && !Task.isCancelled
    }

    func ensureHandshakeCurrent(_ generation: UUID) throws(NetworkAdapterError) {
        guard isHandshakeCurrent(generation) else {
            throw .connectionClosed
        }
    }

    func registerPendingHandshakeMediaTask(_ mediaWS: URLSessionWebSocketTask, generation: UUID) {
        if pendingHandshake?.generation == generation {
            pendingHandshake?.mediaTask = mediaWS
        }
    }

    func setPendingHandshakeControlTask(_ controlWS: URLSessionWebSocketTask, generation: UUID) {
        if pendingHandshake?.generation == generation {
            pendingHandshake?.controlTask = controlWS
        }
    }

    func setPendingHandshakeControlPrefetch(_ prefetch: FirstControlReadBox, generation: UUID) {
        if pendingHandshake?.generation == generation {
            pendingHandshake?.controlPrefetch = prefetch
        }
    }

    func setPendingHandshakeInProvisionalSAS(_ active: Bool, generation: UUID) {
        if pendingHandshake?.generation == generation {
            pendingHandshake?.inProvisionalSASCallback = active
        }
    }

    func cleanupFailedHandshake(generation: UUID, session: URLSession) async {
        let pending = pendingHandshake?.generation == generation ? pendingHandshake : nil
        pending?.mediaTask?.cancel(with: .normalClosure, reason: nil)
        pending?.controlTask?.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
        await pending?.controlPrefetch?.cancel()
        finishPendingHandshake(generation: generation)
    }

    func finishPendingHandshake(generation: UUID) {
        if activeDialGeneration == generation {
            activeDialGeneration = nil
        }
        guard pendingHandshake?.generation == generation else {
            return
        }
        let waiters = pendingHandshake?.cleanupWaiters ?? []
        pendingHandshake = nil
        for waiter in waiters {
            waiter.resume()
        }
    }

    func waitForPendingHandshakeCleanup(generation: UUID) async {
        guard pendingHandshake?.generation == generation else {
            return
        }
        await withCheckedContinuation { continuation in
            if pendingHandshake?.generation == generation {
                pendingHandshake?.cleanupWaiters.append(continuation)
            } else {
                continuation.resume()
            }
        }
    }
}
