import CoreProtocol
import CryptoNoise
import Foundation

extension ClientDualWebSocketTransport {
    func installActiveLanes(
        session: URLSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        control: (task: URLSessionWebSocketTask, transport: TransportSession),
        media: (task: URLSessionWebSocketTask, transport: TransportSession)
    ) {
        let generation = UUID()
        sessionGeneration = generation
        isClosing = false
        urlSession = session
        delegate = sessionDelegate
        controlTask = control.task
        mediaTask = media.task
        controlTransport = control.transport
        mediaSendTransport = media.transport
        mediaReceiveTransport = media.transport
        controlQueue.removeAll()
        mediaQueue.removeAll()
        droppedInboundMediaFrameCount = 0
        inboundTerminalError = nil

        let controlWS = control.task
        let mediaWS = media.task
        controlReaderTask = Task {
            await self.runInboundReader(
                generation: generation,
                isMedia: false,
                task: controlWS,
                delegate: sessionDelegate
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
        controlReaderTask = nil
        mediaReaderTask = nil
        controlQueue.removeAll()
        mediaQueue.removeAll()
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
        delegate sessionDelegate: DualWebSocketSessionDelegate
    ) async {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            let ciphertext: Data
            do throws(NetworkAdapterError) {
                ciphertext = try await receiveBinaryUnbounded(on: task, delegate: sessionDelegate)
            } catch {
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
            await sendHeartbeatControlMessage(.ping(timestampMs: timestampMs), generation: generation)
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
                await sendHeartbeatControlMessage(.pong(timestampMs: timestampMs), generation: generation)
            }
            return true
        case let .pong(timestampMs) where ControlHeartbeat.isHeartbeatTag(timestampMs):
            if var heartbeat = controlHeartbeat {
                _ = heartbeat.receive(message, at: .now)
                controlHeartbeat = heartbeat
            }
            return true
        case .hello, .welcome, .selectDisplay, .focusWindow, .requestKeyframe,
             .setInputEnabled, .ping, .pong, .clipboardText, .revokeSession:
            return false
        }
    }

    private func sendHeartbeatControlMessage(_ message: ControlMessage, generation: UUID) async {
        guard sessionGeneration == generation, !isClosing,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        do {
            try await sendFrame(frame)
        } catch {
            terminate(generation: generation, cause: error)
        }
    }
}
