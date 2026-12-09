import CoreProtocol
import Foundation
import Synchronization

final class SessionTaintRegistry: Sendable {
    private let ids = Mutex<Set<UUID>>([])

    func markTainted(_ sessionID: UUID) {
        ids.withLock { _ = $0.insert(sessionID) }
    }

    func isTainted(_ sessionID: UUID) -> Bool {
        ids.withLock { $0.contains(sessionID) }
    }

    func clear(_ sessionID: UUID) {
        ids.withLock { _ = $0.remove(sessionID) }
    }
}

public struct ControlSendAuthorization: Sendable {
    public let isAuthorized: @Sendable () -> Bool
    public let performAuthorizedSubmit: @Sendable (() -> Void) -> Bool

    public init(
        isAuthorized: @escaping @Sendable () -> Bool,
        performAuthorizedSubmit: @escaping @Sendable (() -> Void) -> Bool
    ) {
        self.isAuthorized = isAuthorized
        self.performAuthorizedSubmit = performAuthorizedSubmit
    }
}

extension QuicStreamChannel: HostSessionWireChannel {
    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        try await sendRaw(data)
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        try await readLengthPrefixedCiphertext()
    }

    func sendEncryptedFrame(
        _ ciphertext: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        try await sendLengthPrefixedCiphertextIfAuthorized(
            ciphertext,
            performAuthorizedSubmit: performAuthorizedSubmit
        )
    }

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        try await readLengthPrefixedCiphertext()
    }
}

private enum SingleHostControlSendOutcome {
    case sent
    case revokedAfterEncrypt
    case failed(NetworkAdapterError)
}

extension HostSessionArbiter {
    func enqueueHostControlFrame(
        _ frame: WireFrame,
        forSession sessionID: UUID,
        authorization: ControlSendAuthorization? = nil
    ) async throws(NetworkAdapterError) -> Bool {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { throw .connectionClosed }
        if let authorization, !authorization.isAuthorized() { return false }
        ensureControlWriter(for: sessionID)
        let result: Result<Bool, NetworkAdapterError> = await withCheckedContinuation { continuation in
            guard let current = activeConnection,
                  current.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(current)
            else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            if let authorization, !authorization.isAuthorized() {
                continuation.resume(returning: .success(false))
                return
            }
            let queued = QueuedHostControlSend(
                frame: frame,
                continuation: continuation,
                authorization: authorization
            )
            controlSendQueues[sessionID, default: []].append(queued)
            resumeControlSendWaiter(for: sessionID)
        }
        return try result.get()
    }

    func enqueueFireAndForgetHostControlFrame(_ frame: WireFrame, forSession sessionID: UUID) {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return }
        ensureControlWriter(for: sessionID)
        let queued = QueuedHostControlSend(frame: frame, continuation: nil, authorization: nil)
        controlSendQueues[sessionID, default: []].append(queued)
        resumeControlSendWaiter(for: sessionID)
    }

    func stopControlWriter(for sessionID: UUID, cause: NetworkAdapterError) {
        controlWriterTasks.removeValue(forKey: sessionID)?.task.cancel()
        resumeControlSendWaiter(for: sessionID)
        clearQuicMediaState(for: sessionID, cause: cause)
        let pending = controlSendQueues.removeValue(forKey: sessionID) ?? []
        for item in pending {
            item.continuation?.resume(returning: .failure(cause))
        }
    }

    func ensureControlWriter(for sessionID: UUID) {
        guard controlWriterTasks[sessionID] == nil else {
            return
        }
        let writerID = UUID()
        let task = Task<Void, Never> { [weak self] in
            await self?.runHostControlWriter(for: sessionID, writerID: writerID)
        }
        controlWriterTasks[sessionID] = (id: writerID, task: task)
    }

    private func runHostControlWriter(for sessionID: UUID, writerID: UUID) async {
        defer {
            if controlWriterTasks[sessionID]?.id == writerID {
                controlWriterTasks.removeValue(forKey: sessionID)
            }
        }
        while !Task.isCancelled {
            guard let item = await nextQueuedHostControlSend(for: sessionID) else {
                return
            }
            if let authorization = item.authorization, !authorization.isAuthorized() {
                item.continuation?.resume(returning: .success(false))
                continue
            }
            let outcome = await performSingleHostControlSend(
                item.frame, forSession: sessionID, authorization: item.authorization
            )
            switch outcome {
            case .sent:
                item.continuation?.resume(returning: .success(true))
            case .revokedAfterEncrypt:
                await terminateSession(sessionID, cause: .connectionClosed)
                item.continuation?.resume(returning: .success(false))
                return
            case let .failed(error):
                await terminateSession(sessionID, cause: error)
                item.continuation?.resume(returning: .failure(error))
                return
            }
        }
    }

    private func performSingleHostControlSend(
        _ frame: WireFrame,
        forSession sessionID: UUID,
        authorization: ControlSendAuthorization?
    ) async -> SingleHostControlSendOutcome {
        guard !taintedSendSessions.isTainted(sessionID),
              var active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return .failed(.connectionClosed) }
        let ciphertext: Data
        do {
            ciphertext = try active.transport.encrypt(frame.encode())
        } catch { return .failed(.noise(error)) }
        activeConnection = active
        let channel = active.channel
        let interceptor = controlWriteInterceptor
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await channel.close() } })
        let deadline = deadlineFromNow(seconds: writeTimeoutSeconds)
        let didSend = Mutex(false)
        let taint = taintedSendSessions
        let submit: (@Sendable (() -> Void) -> Bool)? = authorization.map { auth in
            { @Sendable submitAction in
                if auth.performAuthorizedSubmit(submitAction) {
                    return true
                }
                taint.markTainted(sessionID)
                return false
            }
        }
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(
                deadline,
                lifetime: lifetime,
                onTimeout: { [weak self] in await self?.terminateSession(sessionID, cause: .requestTimedOut) },
                send: {
                    if let authorization, !authorization.isAuthorized() {
                        taint.markTainted(sessionID)
                        return
                    }
                    let sent: Bool
                    if let interceptor {
                        let box = Mutex(true)
                        try await interceptor(ciphertext) { () async throws(NetworkAdapterError) in
                            let delivered = try await channel.sendEncryptedFrame(
                                ciphertext,
                                performAuthorizedSubmit: submit
                            )
                            box.withLock { $0 = delivered }
                        }
                        sent = box.withLock { $0 }
                    } else {
                        sent = try await channel.sendEncryptedFrame(ciphertext, performAuthorizedSubmit: submit)
                    }
                    if !sent { taint.markTainted(sessionID) }
                    didSend.withLock { $0 = sent }
                }
            )
            return didSend.withLock { $0 } ? .sent : .revokedAfterEncrypt
        } catch {
            taint.markTainted(sessionID)
            return .failed(error)
        }
    }

    private func nextQueuedHostControlSend(for sessionID: UUID) async -> QueuedHostControlSend? {
        while !Task.isCancelled {
            if displacedConnections[sessionID] != nil {
                await awaitDisplacementResolution(for: sessionID)
                continue
            }
            if var queue = controlSendQueues[sessionID], !queue.isEmpty {
                let first = queue.removeFirst()
                controlSendQueues[sessionID] = queue
                return first
            }
            if let mediaFrame = dequeueQuicMediaFrame(for: sessionID) {
                return QueuedHostControlSend(frame: mediaFrame, continuation: nil, authorization: nil)
            }
            guard activeConnection?.id == sessionID else {
                return nil
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let hasPendingControl = !(controlSendQueues[sessionID]?.isEmpty ?? true)
                let hasPendingMedia = hasPendingQuicMedia(for: sessionID)
                let sessionLost = activeConnection?.id != sessionID && displacedConnections[sessionID] == nil
                if Task.isCancelled || sessionLost || hasPendingControl || hasPendingMedia {
                    continuation.resume()
                } else {
                    controlSendWaiters[sessionID] = continuation
                }
            }
        }
        return nil
    }

    func resumeControlSendWaiter(for sessionID: UUID) {
        controlSendWaiters.removeValue(forKey: sessionID)?.resume()
    }
}
