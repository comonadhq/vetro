import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

extension ClientQuicTransport {
    func installActiveSession(channel: QuicStreamChannel, transport: TransportSession) {
        let newSessionID = UUID()
        sessionID = newSessionID
        self.channel = channel
        self.transport = transport
        inboundControlQueue.removeAll()
        inboundMediaQueues = MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: 8))
        outboundControlQueue.removeAll()
        outboundMediaQueues = MediaLaneQueues()
        inboundTerminalError = nil
        writerTask = Task {
            await self.runWriterLoop(sessionID: newSessionID)
        }
        readerTask = Task {
            await self.runReaderLoop(sessionID: newSessionID, channel: channel)
        }
    }

    func stopActiveSessionLoops(cause: NetworkAdapterError, clearControlQueue: Bool) {
        writerTask?.cancel()
        readerTask?.cancel()
        writerTask = nil
        readerTask = nil
        resumeWriterWaiter()
        let pendingControls = outboundControlQueue
        outboundControlQueue.removeAll()
        for item in pendingControls {
            item.continuation.resume(returning: .failure(cause))
        }
        outboundMediaQueues.removeAll()
        let bulkWaiters = outboundBulkWaiters
        outboundBulkWaiters.removeAll()
        for waiter in bulkWaiters {
            waiter.resume(returning: .failure(cause))
        }
        inboundMediaQueues.removeAll()
        let inboundBulk = inboundBulkWaiters
        inboundBulkWaiters.removeAll()
        for waiter in inboundBulk {
            waiter.resume(returning: false)
        }
        if clearControlQueue {
            inboundControlQueue.removeAll()
        }
        if inboundTerminalError == nil {
            inboundTerminalError = cause
        }
        while !inboundWaiters.isEmpty, !inboundControlQueue.isEmpty {
            let waiter = inboundWaiters.removeFirst()
            let control = inboundControlQueue.removeFirst()
            waiter.continuation.resume(returning: .success(control))
        }
        let waiters = inboundWaiters
        inboundWaiters.removeAll()
        for waiter in waiters {
            waiter.continuation.resume(returning: .failure(cause))
        }
    }

    func enqueueOutboundControlFrame(
        _ frame: WireFrame,
        sessionID expectedSessionID: UUID
    ) async throws(NetworkAdapterError) {
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            if let terminalError = inboundTerminalError {
                continuation.resume(returning: .failure(terminalError))
                return
            }
            guard sessionID == expectedSessionID, channel != nil, transport != nil else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            outboundControlQueue.append(QueuedOutboundControl(frame: frame, continuation: continuation))
            resumeWriterWaiter()
        }
        try result.get()
    }

    func enqueueOutboundMediaFrame(
        _ frame: WireFrame,
        sessionID expectedSessionID: UUID
    ) async throws(NetworkAdapterError) {
        if frame.channel == .bulk {
            try await enqueueOutboundBulkFrame(frame, sessionID: expectedSessionID)
            return
        }
        guard sessionID == expectedSessionID, channel != nil, transport != nil else {
            throw inboundTerminalError ?? .connectionClosed
        }
        let isKeyframe = frame.channel == .video ? Self.isVideoKeyframe(frame) : false
        let outcome = outboundMediaQueues.enqueue(frame, isKeyframe: isKeyframe)
        if outcome == .frameTooLarge {
            throw .protocolViolation(
                .payloadTooLarge(
                    channel: frame.channel,
                    maxBytes: outboundMediaQueues.limits.audioBytes,
                    actual: frame.payload.count
                )
            )
        }
        if !outboundMediaQueues.isEmpty {
            resumeWriterWaiter()
        }
    }

    func dequeueInboundMediaFrame() -> WireFrame? {
        guard let frame = inboundMediaQueues.dequeue() else {
            return nil
        }
        if frame.channel == .bulk, !inboundBulkWaiters.isEmpty {
            inboundBulkWaiters.removeFirst().resume(returning: true)
        }
        return frame
    }

    func cancelInboundWaiter(id: UUID) {
        guard let index = inboundWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = inboundWaiters.remove(at: index)
        waiter.continuation.resume(returning: .failure(.connectionClosed))
    }

    private func terminateSession(_ expectedSessionID: UUID, cause: NetworkAdapterError) async {
        guard sessionID == expectedSessionID else {
            return
        }
        let existingChannel = channel
        stopActiveSessionLoops(cause: cause, clearControlQueue: false)
        sessionID = nil
        channel = nil
        transport = nil
        await existingChannel?.close()
    }

    private func enqueueOutboundBulkFrame(
        _ frame: WireFrame,
        sessionID expectedSessionID: UUID
    ) async throws(NetworkAdapterError) {
        while sessionID == expectedSessionID, !Task.isCancelled {
            if let terminalError = inboundTerminalError {
                throw terminalError
            }
            switch outboundMediaQueues.enqueue(frame, isKeyframe: false) {
            case .queued:
                resumeWriterWaiter()
                return
            case .bulkFull:
                try await waitForOutboundBulkSpace(sessionID: expectedSessionID)
            case .frameTooLarge:
                throw .protocolViolation(
                    .payloadTooLarge(
                        channel: .bulk,
                        maxBytes: outboundMediaQueues.limits.bulkBytes,
                        actual: frame.payload.count
                    )
                )
            case .notMediaChannel, .droppedVideoDelta, .droppedOldestAudio:
                return
            }
        }
        throw inboundTerminalError ?? .connectionClosed
    }

    private func runWriterLoop(sessionID expectedSessionID: UUID) async {
        while sessionID == expectedSessionID, !Task.isCancelled {
            guard let item = await nextOutboundFrame(sessionID: expectedSessionID) else {
                return
            }
            let result = await performSingleSend(item.frame, sessionID: expectedSessionID)
            item.continuation?.resume(returning: result)
            if case let .failure(error) = result {
                await terminateSession(expectedSessionID, cause: error)
                return
            }
        }
    }

    private func performSingleSend(
        _ frame: WireFrame,
        sessionID expectedSessionID: UUID
    ) async -> Result<Void, NetworkAdapterError> {
        guard sessionID == expectedSessionID, let activeChannel = channel, var activeTransport = transport else {
            return .failure(inboundTerminalError ?? .connectionClosed)
        }
        let ciphertext: Data
        do {
            ciphertext = try activeTransport.encrypt(frame.encode())
        } catch {
            return .failure(.noise(error))
        }
        transport = activeTransport
        let interceptor = writeInterceptor
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await activeChannel.close() } })
        let deadline = deadlineFromNow(seconds: writeTimeoutSeconds)
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(
                deadline,
                lifetime: lifetime,
                onTimeout: { [weak self] in
                    await self?.terminateSession(expectedSessionID, cause: .requestTimedOut)
                },
                send: {
                    if let interceptor {
                        try await interceptor(ciphertext) { () async throws(NetworkAdapterError) in
                            try await activeChannel.sendLengthPrefixedCiphertext(ciphertext)
                        }
                    } else {
                        try await activeChannel.sendLengthPrefixedCiphertext(ciphertext)
                    }
                }
            )
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private func nextOutboundFrame(
        sessionID expectedSessionID: UUID
    ) async -> (frame: WireFrame, continuation: CheckedContinuation<Result<Void, NetworkAdapterError>, Never>?)? {
        while sessionID == expectedSessionID, !Task.isCancelled {
            if !outboundControlQueue.isEmpty {
                let first = outboundControlQueue.removeFirst()
                return (first.frame, first.continuation)
            }
            if let mediaFrame = outboundMediaQueues.dequeue() {
                if mediaFrame.channel == .bulk, !outboundBulkWaiters.isEmpty {
                    outboundBulkWaiters.removeFirst().resume(returning: .success(()))
                }
                return (mediaFrame, nil)
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let hasPending = !outboundControlQueue.isEmpty || !outboundMediaQueues.isEmpty
                if sessionID != expectedSessionID || Task.isCancelled || hasPending {
                    continuation.resume()
                } else {
                    writerWaiter = continuation
                }
            }
        }
        return nil
    }

    private func runReaderLoop(sessionID expectedSessionID: UUID, channel activeChannel: QuicStreamChannel) async {
        while sessionID == expectedSessionID, !Task.isCancelled {
            let ciphertext: Data
            do throws(NetworkAdapterError) {
                ciphertext = try await activeChannel.readLengthPrefixedCiphertext()
            } catch {
                await terminateSession(expectedSessionID, cause: error)
                return
            }
            guard sessionID == expectedSessionID, var latestTransport = transport else {
                return
            }
            let plaintext: Data
            do {
                plaintext = try latestTransport.decrypt(ciphertext)
            } catch {
                transport = latestTransport
                await terminateSession(expectedSessionID, cause: .noise(error))
                return
            }
            transport = latestTransport
            let frame: WireFrame
            do throws(ProtocolError) {
                frame = try WireFrame.decode(plaintext)
            } catch {
                await terminateSession(expectedSessionID, cause: .protocolViolation(error))
                return
            }
            await enqueueInboundFrame(frame, sessionID: expectedSessionID)
        }
    }

    private func enqueueInboundFrame(_ frame: WireFrame, sessionID expectedSessionID: UUID) async {
        guard sessionID == expectedSessionID, inboundTerminalError == nil else {
            return
        }
        if !inboundWaiters.isEmpty {
            let waiter = inboundWaiters.removeFirst()
            waiter.continuation.resume(returning: .success(frame))
            return
        }
        if frame.channel.webSocketLane == .control {
            inboundControlQueue.append(frame)
            return
        }
        if frame.channel == .bulk {
            await enqueueInboundBulkFrame(frame, sessionID: expectedSessionID)
            return
        }
        let isKeyframe = frame.channel == .video ? Self.isVideoKeyframe(frame) : false
        _ = inboundMediaQueues.enqueue(frame, isKeyframe: isKeyframe)
    }

    private func enqueueInboundBulkFrame(_ frame: WireFrame, sessionID expectedSessionID: UUID) async {
        while sessionID == expectedSessionID, inboundTerminalError == nil, !Task.isCancelled {
            if !inboundWaiters.isEmpty {
                let waiter = inboundWaiters.removeFirst()
                waiter.continuation.resume(returning: .success(frame))
                return
            }
            switch inboundMediaQueues.enqueue(frame, isKeyframe: false) {
            case .queued:
                return
            case .bulkFull:
                let canContinue = await waitForInboundBulkSpace(sessionID: expectedSessionID)
                if !canContinue {
                    return
                }
            case .frameTooLarge, .notMediaChannel, .droppedVideoDelta, .droppedOldestAudio:
                return
            }
        }
    }

    private func waitForOutboundBulkSpace(sessionID expectedSessionID: UUID) async throws(NetworkAdapterError) {
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            if let terminalError = inboundTerminalError {
                continuation.resume(returning: .failure(terminalError))
            } else if sessionID != expectedSessionID || Task.isCancelled {
                continuation.resume(returning: .failure(.connectionClosed))
            } else {
                outboundBulkWaiters.append(continuation)
            }
        }
        try result.get()
    }

    private func waitForInboundBulkSpace(sessionID expectedSessionID: UUID) async -> Bool {
        await withCheckedContinuation { continuation in
            if sessionID != expectedSessionID || inboundTerminalError != nil || Task.isCancelled {
                continuation.resume(returning: false)
            } else {
                inboundBulkWaiters.append(continuation)
            }
        }
    }

    private func resumeWriterWaiter() {
        let waiter = writerWaiter
        writerWaiter = nil
        waiter?.resume()
    }

    private static func isVideoKeyframe(_ frame: WireFrame) -> Bool {
        guard frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) else {
            return false
        }
        return packet.isKeyframe
    }
}
