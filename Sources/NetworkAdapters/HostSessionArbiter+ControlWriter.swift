import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization

extension QuicStreamChannel: HostSessionWireChannel {
    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        try await sendRaw(data)
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        try await readLengthPrefixedCiphertext(
            maxCiphertextBytes: HandshakeConfirmation.maxConfirmationCiphertextBytes
        )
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

    func sendSelectedEncryptedFrame(
        _ performSelectionAndSubmit: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError) {
        guard !isClosed else {
            throw .connectionClosed
        }
        let connection = connection
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let resumed = Mutex(false)
                    let submitted = Mutex(false)
                    let submitError = performSelectionAndSubmit { ciphertext in
                        let packet: Data
                        do throws(NetworkAdapterError) {
                            packet = try Self.lengthPrefixedPacket(ciphertext)
                        } catch {
                            return error
                        }
                        submitted.withLock { $0 = true }
                        connection.send(content: packet, completion: .contentProcessed { error in
                            let shouldResume = resumed.withLock { already in
                                guard !already else { return false }
                                already = true
                                return true
                            }
                            guard shouldResume else { return }
                            if let error {
                                continuation.resume(
                                    throwing: NetworkAdapterError.connectionFailed(error.localizedDescription)
                                )
                            } else {
                                continuation.resume(returning: ())
                            }
                        })
                        return nil
                    }
                    if let submitError, !submitted.withLock({ $0 }) {
                        continuation.resume(throwing: submitError)
                    } else if !submitted.withLock({ $0 }) {
                        continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                    }
                }
            } onCancel: {
                connection.cancel()
            }
        } catch let adapterError as NetworkAdapterError {
            throw adapterError
        } catch {
            throw .connectionFailed(error.localizedDescription)
        }
    }

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        try await readLengthPrefixedCiphertext()
    }

    func readEncryptedFrame(maxCiphertextBytes: Int) async throws(NetworkAdapterError) -> Data {
        try await readLengthPrefixedCiphertext(maxCiphertextBytes: maxCiphertextBytes)
    }
}

private enum SingleHostControlSendOutcome {
    case sent
    case sentSelected(usedPrimary: Bool)
    case revokedAfterEncrypt
    case failed(NetworkAdapterError)
}

extension HostSessionArbiter {
    struct QueuedHostControlSend {
        let frame: WireFrame
        let fallbackFrame: WireFrame?
        let continuation: CheckedContinuation<Result<Bool, NetworkAdapterError>, Never>?
        let authorization: ControlSendAuthorization?
        var isHeartbeatAnswer = false
    }

    public func sendSelectedFrame(
        primary: WireFrame,
        fallback: WireFrame,
        forSession sessionID: UUID? = nil,
        authorization: ControlSendAuthorization
    ) async throws(NetworkAdapterError) -> Bool {
        guard let active = activeConnection,
              sessionID == nil || active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { throw .connectionClosed }
        return try await enqueueHostControlFrame(
            primary,
            fallbackFrame: fallback,
            forSession: active.id,
            authorization: authorization
        )
    }

    func inFlightControlSendWaiterCount(for sessionID: UUID) -> Int {
        inFlightControlSendWaiters[sessionID]?.count ?? 0
    }

    func awaitInFlightControlSend(for sessionID: UUID) async {
        while inFlightControlSends.contains(sessionID) {
            await withCheckedContinuation { continuation in
                if !inFlightControlSends.contains(sessionID) {
                    continuation.resume()
                } else {
                    inFlightControlSendWaiters[sessionID, default: []].append(continuation)
                }
            }
        }
    }

    func finishInFlightControlSend(for sessionID: UUID) {
        inFlightControlSends.remove(sessionID)
        let waiters = inFlightControlSendWaiters.removeValue(forKey: sessionID) ?? []
        for waiter in waiters {
            waiter.resume()
        }
    }

    func cleanupDisplacedConnection(_ previous: ActiveConnection, clearActive: Bool) async {
        stopControlWriter(for: previous.id, cause: .connectionClosed)
        stopFrameDispatchLoop(for: previous.id)
        liveSessionIDs.remove(previous.id)
        if clearActive {
            activeConnection = nil
        }
        resumeDisplacementWaiters(for: previous.id)
        await previous.mediaSender?.closeMedia()
        await previous.channel.close()
    }

    func enqueueHostControlFrame(
        _ frame: WireFrame,
        fallbackFrame: WireFrame? = nil,
        forSession sessionID: UUID,
        authorization: ControlSendAuthorization? = nil
    ) async throws(NetworkAdapterError) -> Bool {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { throw .connectionClosed }
        if fallbackFrame == nil, let authorization, !authorization.isAuthorized() {
            return false
        }
        ensureControlWriter(for: sessionID)
        let result: Result<Bool, NetworkAdapterError> = await withCheckedContinuation { continuation in
            guard let current = activeConnection,
                  current.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(current)
            else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            if fallbackFrame == nil, let authorization, !authorization.isAuthorized() {
                continuation.resume(returning: .success(false))
                return
            }
            let queued = QueuedHostControlSend(
                frame: frame,
                fallbackFrame: fallbackFrame,
                continuation: continuation,
                authorization: authorization
            )
            controlSendQueues[sessionID, default: []].append(queued)
            resumeControlSendWaiter(for: sessionID)
        }
        return try result.get()
    }

    func enqueueFireAndForgetHostControlFrame(
        _ frame: WireFrame,
        forSession sessionID: UUID,
        isHeartbeatAnswer: Bool = false
    ) {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return }
        ensureControlWriter(for: sessionID)
        let queued = QueuedHostControlSend(
            frame: frame,
            fallbackFrame: nil,
            continuation: nil,
            authorization: nil,
            isHeartbeatAnswer: isHeartbeatAnswer
        )
        if isHeartbeatAnswer,
           let waiting = controlSendQueues[sessionID]?.firstIndex(where: \.isHeartbeatAnswer) {
            controlSendQueues[sessionID]?[waiting] = queued
        } else {
            controlSendQueues[sessionID, default: []].append(queued)
        }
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
            finishInFlightControlSend(for: sessionID)
            if controlWriterTasks[sessionID]?.id == writerID {
                controlWriterTasks.removeValue(forKey: sessionID)
            }
        }
        while !Task.isCancelled {
            guard let item = await nextQueuedHostControlSend(for: sessionID) else {
                return
            }
            if item.fallbackFrame == nil, let authorization = item.authorization, !authorization.isAuthorized() {
                item.continuation?.resume(returning: .success(false))
                continue
            }
            let outcome: SingleHostControlSendOutcome = if let fallback = item.fallbackFrame {
                await performSelectedHostControlSend(
                    primary: item.frame,
                    fallback: fallback,
                    forSession: sessionID,
                    authorization: item.authorization
                )
            } else {
                await performSingleHostControlSend(
                    item.frame, forSession: sessionID, authorization: item.authorization
                )
            }
            switch outcome {
            case .sent:
                finishInFlightControlSend(for: sessionID)
                item.continuation?.resume(returning: .success(true))
            case let .sentSelected(usedPrimary):
                finishInFlightControlSend(for: sessionID)
                item.continuation?.resume(returning: .success(usedPrimary))
            case .revokedAfterEncrypt:
                await terminateSession(sessionID, cause: .connectionClosed)
                finishInFlightControlSend(for: sessionID)
                item.continuation?.resume(returning: .success(false))
                return
            case let .failed(error):
                await terminateSession(sessionID, cause: error)
                finishInFlightControlSend(for: sessionID)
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
        guard var active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return .failed(.connectionClosed) }
        let ciphertext: Data
        do {
            ciphertext = try active.transport.encrypt(frame.encode())
        } catch { return .failed(.noise(error)) }
        activeConnection = active
        inFlightControlSends.insert(sessionID)
        let channel = active.channel
        let interceptor = controlWriteInterceptor
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await channel.close() } })
        let deadline = deadlineFromNow(seconds: writeTimeoutSeconds)
        let didSend = Mutex(false)
        let submit = authorization?.performAuthorizedSubmit
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(
                deadline,
                lifetime: lifetime,
                onTimeout: { [weak self] in await self?.terminateSession(sessionID, cause: .requestTimedOut) },
                send: {
                    if let authorization, !authorization.isAuthorized() {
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
                    didSend.withLock { $0 = sent }
                }
            )
            return didSend.withLock { $0 } ? .sent : .revokedAfterEncrypt
        } catch { return .failed(error) }
    }

    private func performSelectedHostControlSend(
        primary: WireFrame,
        fallback: WireFrame,
        forSession sessionID: UUID,
        authorization: ControlSendAuthorization?
    ) async -> SingleHostControlSendOutcome {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return .failed(.connectionClosed) }
        inFlightControlSends.insert(sessionID)
        let channel = active.channel
        let interceptor = controlWriteInterceptor
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await channel.close() } })
        let deadline = deadlineFromNow(seconds: writeTimeoutSeconds)
        let box = SelectedCiphertextBox(transport: active.transport)
        let selectAndSubmit = Self.makeSelectedCiphertextSubmit(
            primary: primary,
            fallback: fallback,
            authorization: authorization,
            box: box
        )
        defer {
            if let updated = box.encryptedTransport() {
                adoptEncryptedSendCipher(updated, forSession: sessionID)
            }
        }
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(
                deadline,
                lifetime: lifetime,
                onTimeout: { [weak self] in await self?.terminateSession(sessionID, cause: .requestTimedOut) },
                send: {
                    if let interceptor {
                        try await interceptor(Data()) { () async throws(NetworkAdapterError) in
                            try await channel.sendSelectedEncryptedFrame(selectAndSubmit)
                        }
                    } else {
                        try await channel.sendSelectedEncryptedFrame(selectAndSubmit)
                    }
                }
            )
            return .sentSelected(usedPrimary: box.didSelectPrimary())
        } catch { return .failed(error) }
    }

    private static func makeSelectedCiphertextSubmit(
        primary: WireFrame,
        fallback: WireFrame,
        authorization: ControlSendAuthorization?,
        box: SelectedCiphertextBox
    ) -> SelectedCiphertextSubmit {
        { submitCiphertext in
            var capturedError: NetworkAdapterError?
            let execute: (Bool) -> Void = { isPrimary in
                do throws(NetworkAdapterError) {
                    let ciphertext = try box.encrypt(isPrimary ? primary : fallback, isPrimary: isPrimary)
                    capturedError = submitCiphertext(ciphertext)
                } catch {
                    capturedError = error
                }
            }
            if let authorization {
                authorization.performSelectedSubmit(execute)
            } else {
                execute(true)
            }
            return capturedError
        }
    }

    private func adoptEncryptedSendCipher(_ updated: TransportSession, forSession sessionID: UUID) {
        if var current = activeConnection, current.id == sessionID {
            current.transport.adoptSendCipher(from: updated)
            activeConnection = current
        } else if var displaced = displacedConnections[sessionID] {
            displaced.transport.adoptSendCipher(from: updated)
            displacedConnections[sessionID] = displaced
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
                return QueuedHostControlSend(
                    frame: mediaFrame,
                    fallbackFrame: nil,
                    continuation: nil,
                    authorization: nil
                )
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
