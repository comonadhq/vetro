import CoreProtocol
import CryptoNoise
import Foundation

extension ClientDualWebSocketTransport {
    func installActiveLanes(
        session: URLSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        control: (task: URLSessionWebSocketTask, transport: TransportSession),
        media: (task: URLSessionWebSocketTask, transport: TransportSession),
        controlPrefetch: FirstControlReadBox? = nil
    ) {
        let generation = UUID()
        sessionGeneration = generation
        isClosing = false
        urlSession = session
        delegate = sessionDelegate
        controlTask = control.task
        mediaTask = media.task
        activeControlPrefetch = controlPrefetch
        controlTransport = control.transport
        mediaSendTransport = media.transport
        mediaReceiveTransport = media.transport
        controlQueue.removeAll()
        mediaQueue.removeAll()
        pendingRevocationFrame = nil
        controlSendQueue.removeAll()
        droppedInboundMediaFrameCount = 0
        inboundTerminalError = nil

        let controlWS = control.task
        let mediaWS = media.task
        controlWriterTask = Task {
            await self.runControlWriter(generation: generation)
        }
        controlReaderTask = Task {
            await self.runInboundReader(
                generation: generation,
                isMedia: false,
                task: controlWS,
                delegate: sessionDelegate,
                controlPrefetch: controlPrefetch
            )
        }
        mediaReaderTask = Task {
            await self.runInboundReader(
                generation: generation,
                isMedia: true,
                task: mediaWS,
                delegate: sessionDelegate
            )
        }
        startHeartbeatIfEnabled(generation: generation)
    }

    func terminate(generation: UUID, cause: NetworkAdapterError) {
        guard sessionGeneration == generation, !isClosing else {
            return
        }
        isClosing = true
        heartbeatTask?.cancel()
        heartbeatTask = nil
        controlHeartbeat = nil
        controlReaderTask?.cancel()
        mediaReaderTask?.cancel()
        controlWriterTask?.cancel()
        controlReaderTask = nil
        mediaReaderTask = nil
        controlWriterTask = nil
        let prefetch = activeControlPrefetch
        activeControlPrefetch = nil
        if let prefetch {
            Task { await prefetch.cancel() }
        }
        failPendingControlSends(with: cause)
        preserveQueuedRevocationFrameIfPresent()
        controlQueue.removeAll()
        mediaQueue.removeAll()
        if !inboundWaiters.isEmpty, let revocation = consumePendingRevocationFrame() {
            let entry = inboundWaiters.removeFirst()
            entry.continuation.resume(returning: .success(revocation))
        }
        finishInboundQueue(with: cause)
        controlTask?.cancel(with: .goingAway, reason: nil)
        mediaTask?.cancel(with: .goingAway, reason: nil)
        controlTask = nil
        mediaTask = nil
        controlTransport = nil
        mediaSendTransport = nil
        mediaReceiveTransport = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        delegate = nil
    }

    func dequeueNextInboundFrame() -> WireFrame? {
        if !controlQueue.isEmpty {
            return controlQueue.removeFirst()
        }
        if !mediaQueue.isEmpty {
            return mediaQueue.removeFirst()
        }
        return nil
    }

    func enqueueInboundFrame(_ frame: WireFrame, isMedia: Bool) {
        guard !isClosing, inboundTerminalError == nil else {
            return
        }
        if !inboundWaiters.isEmpty {
            let entry = inboundWaiters.removeFirst()
            entry.continuation.resume(returning: .success(frame))
            return
        }
        if isMedia {
            while mediaQueue.count >= maxPendingMediaFrames {
                mediaQueue.removeFirst()
                droppedInboundMediaFrameCount &+= 1
            }
            mediaQueue.append(frame)
        } else {
            controlQueue.append(frame)
        }
    }

    func finishInboundQueue(with error: NetworkAdapterError) {
        if inboundTerminalError == nil {
            inboundTerminalError = error
        }
        let waiters = inboundWaiters
        inboundWaiters.removeAll()
        for entry in waiters {
            entry.continuation.resume(returning: .failure(error))
        }
    }

    func cancelInboundWaiter(id: UUID) {
        guard let index = inboundWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let entry = inboundWaiters.remove(at: index)
        entry.continuation.resume(returning: .failure(.connectionClosed))
    }

    func runInboundReader(
        generation: UUID,
        isMedia: Bool,
        task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        controlPrefetch: FirstControlReadBox? = nil
    ) async {
        var pendingPrefetch = controlPrefetch
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            let ciphertext: Data
            do throws(NetworkAdapterError) {
                if let prefetch = pendingPrefetch {
                    pendingPrefetch = nil
                    ciphertext = try await prefetch.consumeFirstMessage()
                    if sessionGeneration == generation {
                        activeControlPrefetch = nil
                    }
                } else {
                    ciphertext = try await receiveBinaryUnbounded(on: task, delegate: sessionDelegate)
                }
            } catch {
                if isMedia {
                    await waitBrieflyForControlRevocation(generation: generation)
                }
                terminate(generation: generation, cause: error)
                return
            }
            guard sessionGeneration == generation, !isClosing else {
                return
            }
            let frame: WireFrame
            do throws(NetworkAdapterError) {
                frame = try decryptInboundFrame(ciphertext, isMedia: isMedia)
            } catch {
                terminate(generation: generation, cause: error)
                return
            }
            if !isMedia, await handleInboundHeartbeatIfNeeded(frame, generation: generation) {
                continue
            }
            enqueueInboundFrame(frame, isMedia: isMedia)
        }
    }

    func decryptInboundFrame(_ ciphertext: Data, isMedia: Bool) throws(NetworkAdapterError) -> WireFrame {
        let plaintext: Data
        if isMedia {
            guard var media = mediaReceiveTransport else {
                throw .connectionClosed
            }
            do {
                plaintext = try media.decrypt(ciphertext)
            } catch {
                mediaReceiveTransport = media
                throw .noise(error)
            }
            mediaReceiveTransport = media
        } else {
            guard var control = controlTransport else {
                throw .connectionClosed
            }
            do {
                plaintext = try control.decrypt(ciphertext)
            } catch {
                controlTransport = control
                throw .noise(error)
            }
            controlTransport = control
        }
        do throws(ProtocolError) {
            return try WireFrame.decode(plaintext)
        } catch {
            throw .protocolViolation(error)
        }
    }

    private func startHeartbeatIfEnabled(generation: UUID) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        guard heartbeatPolicy.isEnabled else {
            controlHeartbeat = nil
            return
        }
        let heartbeat = ControlHeartbeat(policy: heartbeatPolicy, now: .now)
        controlHeartbeat = heartbeat
        let cadence = heartbeat.tickCadence
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: cadence)
                } catch {
                    return
                }
                guard let self else {
                    return
                }
                let keepRunning = await self.runClientHeartbeatTick(generation: generation)
                if !keepRunning {
                    return
                }
            }
        }
    }

    private func runClientHeartbeatTick(generation: UUID) async -> Bool {
        guard sessionGeneration == generation, !isClosing, var heartbeat = controlHeartbeat else {
            return false
        }
        let action = heartbeat.tick(at: .now)
        controlHeartbeat = heartbeat
        switch action {
        case .none, .measuredRTT, .sendPong:
            return true
        case let .sendPing(timestampMs):
            sendHeartbeatControlMessage(.ping(timestampMs: timestampMs), generation: generation)
            return sessionGeneration == generation && !isClosing
        case .expired:
            terminate(generation: generation, cause: .requestTimedOut)
            return false
        }
    }

    private func handleInboundHeartbeatIfNeeded(_ frame: WireFrame, generation: UUID) async -> Bool {
        guard frame.channel == .control,
              let message = try? ControlMessage.decode(frame.payload)
        else {
            return false
        }
        switch message {
        case let .ping(timestampMs) where ControlHeartbeat.isHeartbeatTag(timestampMs):
            if var heartbeat = controlHeartbeat {
                _ = heartbeat.receive(message, at: .now)
                controlHeartbeat = heartbeat
            }
            if !dropOutboundHeartbeatPongs {
                sendHeartbeatControlMessage(.pong(timestampMs: timestampMs), generation: generation)
            }
            return true
        case let .pong(timestampMs) where ControlHeartbeat.isHeartbeatTag(timestampMs):
            if var heartbeat = controlHeartbeat {
                _ = heartbeat.receive(message, at: .now)
                controlHeartbeat = heartbeat
            }
            return true
        case .hello, .welcome, .selectDisplay, .focusWindow, .requestKeyframe,
             .setInputEnabled, .ping, .pong, .clipboardText, .revokeSession,
             .configureVirtualDisplay, .displaysUpdated, .listWindows,
             .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .audioState, .fileTransfer:
            return false
        }
    }

    private func sendHeartbeatControlMessage(_ message: ControlMessage, generation: UUID) {
        guard sessionGeneration == generation, !isClosing,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        enqueueFireAndForgetControlFrame(frame, generation: generation)
    }

    func enqueueSerializedControlFrame(
        _ frame: WireFrame,
        generation: UUID
    ) async throws(NetworkAdapterError) {
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        guard sessionGeneration == generation, !isClosing, controlTask != nil, controlTransport != nil else {
            throw .connectionClosed
        }
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            if let terminalError = inboundTerminalError {
                continuation.resume(returning: .failure(terminalError))
                return
            }
            guard sessionGeneration == generation, !isClosing, controlTask != nil else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            controlSendQueue.append(QueuedControlSend(frame: frame, continuation: continuation))
            resumeControlSendWaiter()
        }
        switch result {
        case .success:
            return
        case let .failure(error):
            throw error
        }
    }

    func enqueueFireAndForgetControlFrame(_ frame: WireFrame, generation: UUID) {
        guard sessionGeneration == generation, !isClosing, inboundTerminalError == nil, controlTask != nil else {
            return
        }
        controlSendQueue.append(QueuedControlSend(frame: frame, continuation: nil))
        resumeControlSendWaiter()
    }

    func sendSerializedMediaFrame(
        _ frame: WireFrame,
        generation: UUID
    ) async throws(NetworkAdapterError) {
        await acquireMediaSendTurn()
        defer { releaseMediaSendTurn() }
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        guard sessionGeneration == generation, !isClosing,
              let mediaTask, var mediaSend = mediaSendTransport, let delegate
        else {
            throw .connectionClosed
        }
        let ciphertext: Data
        do {
            ciphertext = try mediaSend.encrypt(frame.encode())
        } catch {
            terminate(generation: generation, cause: .noise(error))
            throw .noise(error)
        }
        mediaSendTransport = mediaSend
        do throws(NetworkAdapterError) {
            try await sendBinary(ciphertext, on: mediaTask, delegate: delegate, timeoutSeconds: 15.0)
        } catch {
            terminate(generation: generation, cause: error)
            throw error
        }
    }

    private func runControlWriter(generation: UUID) async {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            guard let item = await nextQueuedControlSend(generation: generation) else {
                return
            }
            let result = await performSingleControlSend(item.frame, generation: generation)
            item.continuation?.resume(returning: result)
            if case let .failure(error) = result {
                terminate(generation: generation, cause: error)
                return
            }
        }
    }

    private func performSingleControlSend(
        _ frame: WireFrame,
        generation: UUID
    ) async -> Result<Void, NetworkAdapterError> {
        guard sessionGeneration == generation, !isClosing,
              let controlTask, var control = controlTransport, let delegate
        else {
            return .failure(inboundTerminalError ?? .connectionClosed)
        }
        let ciphertext: Data
        do {
            ciphertext = try control.encrypt(frame.encode())
        } catch {
            return .failure(.noise(error))
        }
        controlTransport = control
        do throws(NetworkAdapterError) {
            if let interceptor = controlWriteInterceptor {
                try await interceptor(ciphertext) { [self] () async throws(NetworkAdapterError) in
                    try await self.sendBinary(ciphertext, on: controlTask, delegate: delegate, timeoutSeconds: 15.0)
                }
            } else {
                try await sendBinary(ciphertext, on: controlTask, delegate: delegate, timeoutSeconds: 15.0)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private func nextQueuedControlSend(generation: UUID) async -> QueuedControlSend? {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            if !controlSendQueue.isEmpty {
                return controlSendQueue.removeFirst()
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if sessionGeneration != generation || isClosing || Task.isCancelled || !controlSendQueue.isEmpty {
                    continuation.resume()
                } else {
                    controlSendWaiter = continuation
                }
            }
        }
        return nil
    }

    private func resumeControlSendWaiter() {
        let waiter = controlSendWaiter
        controlSendWaiter = nil
        waiter?.resume()
    }

    func failPendingControlSends(with cause: NetworkAdapterError) {
        resumeControlSendWaiter()
        let pending = controlSendQueue
        controlSendQueue.removeAll()
        for item in pending {
            item.continuation?.resume(returning: .failure(cause))
        }
    }

    func consumePendingRevocationFrame() -> WireFrame? {
        let frame = pendingRevocationFrame
        pendingRevocationFrame = nil
        return frame
    }

    private func preserveQueuedRevocationFrameIfPresent() {
        guard pendingRevocationFrame == nil else {
            return
        }
        pendingRevocationFrame = controlQueue.first { frame in
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload),
                  case .revokeSession = message
            else {
                return false
            }
            return true
        }
    }

    private func waitBrieflyForControlRevocation(generation: UUID) async {
        let deadline = ContinuousClock.now + .milliseconds(30)
        while sessionGeneration == generation,
              !isClosing,
              pendingRevocationFrame == nil,
              controlQueue.isEmpty,
              ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func acquireMediaSendTurn() async {
        if !isSendingMedia {
            isSendingMedia = true
            return
        }
        await withCheckedContinuation { continuation in
            mediaSendWaiters.append(continuation)
        }
    }

    private func releaseMediaSendTurn() {
        if !mediaSendWaiters.isEmpty {
            mediaSendWaiters.removeFirst().resume()
        } else {
            isSendingMedia = false
        }
    }
}
