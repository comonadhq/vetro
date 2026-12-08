import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

extension ClientDualWebSocketTransport {
    private struct ProbeExecutionContext {
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let startedAt: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let timeoutSeconds: TimeInterval
        let lifetime: CompositeSocketLifetime
    }

    public func flushInboundAudio() {
        inboundMediaQueues.flushAudio()
    }

    func setMediaWriteInterceptorForTesting(
        _ interceptor: (
            @Sendable (
                Data,
                @escaping @Sendable () async throws(NetworkAdapterError) -> Void
            ) async throws(NetworkAdapterError) -> Void
        )?
    ) {
        mediaWriteInterceptor = interceptor
    }

    public func probe(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> DualWebSocketProbeResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let startedAt = ContinuousClock.now
        let deadline = deadlineFromNow(seconds: clampedTimeout)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(delegate: sessionDelegate, timeoutSeconds: clampedTimeout)
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { session.invalidateAndCancel() })
        defer { session.invalidateAndCancel() }
        let context = ProbeExecutionContext(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            session: session,
            delegate: sessionDelegate,
            startedAt: startedAt,
            deadline: deadline,
            timeoutSeconds: clampedTimeout,
            lifetime: lifetime
        )

        return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
            try await self.executeProbe(context)
        }
    }

    private func executeProbe(
        _ context: ProbeExecutionContext
    ) async throws(NetworkAdapterError) -> DualWebSocketProbeResult {
        let controlWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { controlWS.cancel(with: .normalClosure, reason: nil) })
        defer { controlWS.cancel(with: .normalClosure, reason: nil) }

        var handshake = try makeClientHandshakeState(
            pattern: .ik,
            hostPublicKey: context.hostPublicKey,
            preSharedKey: nil
        )
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: Data())
        } catch {
            throw .noise(error)
        }
        let clientWire = try HandshakeClientMessage.probe(noiseMessage1: message1).encode()
        try await sendBinary(clientWire, on: controlWS, delegate: context.delegate, deadline: context.deadline)
        let serverRespBytes = try await receiveBinary(
            on: controlWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        let serverResponse = try HandshakeServerResponse.decode(serverRespBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        try await completeControlConfirmation(
            on: controlWS,
            transport: &finalized.controlSession,
            delegate: context.delegate,
            deadline: context.deadline
        )

        let mediaWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.mediaPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { mediaWS.cancel(with: .normalClosure, reason: nil) })
        defer { mediaWS.cancel(with: .normalClosure, reason: nil) }
        _ = try await bindMediaLane(
            subsession: finalized.mediaSubsession,
            mode: .probe,
            on: mediaWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        let elapsed = context.startedAt.duration(to: .now)
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        return DualWebSocketProbeResult(
            shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
            latencyMs: max(1, ms)
        )
    }

    func resetMediaLaneState() {
        inboundMediaQueues = MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: maxPendingMediaFrames))
        outboundMediaQueues = MediaLaneQueues()
        resumeOutboundMediaWaiter()
        failOutboundBulkWaiters(with: .connectionClosed)
        resumeAllInboundBulkWaiters(false)
    }

    func stopMediaLaneState(cause: NetworkAdapterError) {
        inboundMediaQueues.removeAll()
        outboundMediaQueues.removeAll()
        resumeOutboundMediaWaiter()
        failOutboundBulkWaiters(with: cause)
        resumeAllInboundBulkWaiters(false)
    }

    func enqueueOutboundMediaFrame(
        _ frame: WireFrame,
        generation: UUID
    ) async throws(NetworkAdapterError) {
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        guard sessionGeneration == generation, !isClosing, mediaTask != nil, mediaSendTransport != nil else {
            throw .connectionClosed
        }
        if frame.channel == .bulk {
            try await enqueueOutboundBulkFrame(frame, generation: generation)
            return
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
            resumeOutboundMediaWaiter()
        }
    }

    func dequeueNextInboundMediaFrame() -> WireFrame? {
        guard let frame = inboundMediaQueues.dequeue() else {
            return nil
        }
        if frame.channel == .bulk {
            resumeNextInboundBulkWaiter()
        }
        return frame
    }

    func enqueueInboundMediaFrame(_ frame: WireFrame, generation: UUID) async {
        if frame.channel == .bulk {
            await enqueueInboundBulkFrame(frame, generation: generation)
            return
        }
        let isKeyframe = frame.channel == .video ? Self.isVideoKeyframe(frame) : false
        _ = inboundMediaQueues.enqueue(frame, isKeyframe: isKeyframe)
    }

    func runMediaWriter(generation: UUID) async {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            guard let frame = await nextOutboundMediaFrame(generation: generation) else {
                return
            }
            let result = await performSingleMediaSend(frame, generation: generation)
            if case let .failure(error) = result {
                terminate(generation: generation, cause: error)
                return
            }
        }
    }

    private func enqueueOutboundBulkFrame(
        _ frame: WireFrame,
        generation: UUID
    ) async throws(NetworkAdapterError) {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            if let terminalError = inboundTerminalError {
                throw terminalError
            }
            switch outboundMediaQueues.enqueue(frame, isKeyframe: false) {
            case .queued:
                resumeOutboundMediaWaiter()
                return
            case .bulkFull:
                try await waitForOutboundBulkSpace(generation: generation)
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

    private func enqueueInboundBulkFrame(_ frame: WireFrame, generation: UUID) async {
        while sessionGeneration == generation, !isClosing, inboundTerminalError == nil, !Task.isCancelled {
            if !inboundWaiters.isEmpty {
                let entry = inboundWaiters.removeFirst()
                entry.continuation.resume(returning: .success(frame))
                return
            }
            switch inboundMediaQueues.enqueue(frame, isKeyframe: false) {
            case .queued:
                return
            case .bulkFull:
                let canContinue = await waitForInboundBulkSpace(generation: generation)
                if !canContinue {
                    return
                }
            case .frameTooLarge, .notMediaChannel, .droppedVideoDelta, .droppedOldestAudio:
                return
            }
        }
    }

    private func performSingleMediaSend(
        _ frame: WireFrame,
        generation: UUID
    ) async -> Result<Void, NetworkAdapterError> {
        guard sessionGeneration == generation, !isClosing,
              let mediaTask, var mediaSend = mediaSendTransport, let delegate
        else {
            return .failure(inboundTerminalError ?? .connectionClosed)
        }
        let ciphertext: Data
        do {
            ciphertext = try mediaSend.encrypt(frame.encode())
        } catch {
            return .failure(.noise(error))
        }
        mediaSendTransport = mediaSend
        do throws(NetworkAdapterError) {
            if let interceptor = mediaWriteInterceptor {
                try await interceptor(ciphertext) { [self] () async throws(NetworkAdapterError) in
                    try await self.sendBinary(ciphertext, on: mediaTask, delegate: delegate, timeoutSeconds: 15.0)
                }
            } else {
                try await sendBinary(ciphertext, on: mediaTask, delegate: delegate, timeoutSeconds: 15.0)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private func nextOutboundMediaFrame(generation: UUID) async -> WireFrame? {
        while sessionGeneration == generation, !isClosing, !Task.isCancelled {
            if let frame = outboundMediaQueues.dequeue() {
                if frame.channel == .bulk {
                    resumeNextOutboundBulkWaiter()
                }
                return frame
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if sessionGeneration != generation || isClosing || Task.isCancelled || !outboundMediaQueues.isEmpty {
                    continuation.resume()
                } else {
                    outboundMediaWaiter = continuation
                }
            }
        }
        return nil
    }

    private func waitForOutboundBulkSpace(generation: UUID) async throws(NetworkAdapterError) {
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            if let terminalError = inboundTerminalError {
                continuation.resume(returning: .failure(terminalError))
            } else if sessionGeneration != generation || isClosing || Task.isCancelled {
                continuation.resume(returning: .failure(.connectionClosed))
            } else {
                outboundBulkWaiters.append(continuation)
            }
        }
        try result.get()
    }

    private func waitForInboundBulkSpace(generation: UUID) async -> Bool {
        await withCheckedContinuation { continuation in
            if sessionGeneration != generation || isClosing || inboundTerminalError != nil || Task.isCancelled {
                continuation.resume(returning: false)
            } else {
                inboundBulkWaiters.append(continuation)
            }
        }
    }

    private func resumeOutboundMediaWaiter() {
        let waiter = outboundMediaWaiter
        outboundMediaWaiter = nil
        waiter?.resume()
    }

    private func resumeNextOutboundBulkWaiter() {
        if !outboundBulkWaiters.isEmpty {
            outboundBulkWaiters.removeFirst().resume(returning: .success(()))
        }
    }

    private func failOutboundBulkWaiters(with cause: NetworkAdapterError) {
        let waiters = outboundBulkWaiters
        outboundBulkWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: .failure(cause))
        }
    }

    private func resumeNextInboundBulkWaiter() {
        if !inboundBulkWaiters.isEmpty {
            inboundBulkWaiters.removeFirst().resume(returning: true)
        }
    }

    private func resumeAllInboundBulkWaiters(_ value: Bool) {
        let waiters = inboundBulkWaiters
        inboundBulkWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: value)
        }
    }

    private static func isVideoKeyframe(_ frame: WireFrame) -> Bool {
        guard frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) else {
            return false
        }
        return packet.isKeyframe
    }
}
