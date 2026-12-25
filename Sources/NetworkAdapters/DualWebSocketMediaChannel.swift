import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

actor DualWebSocketMediaChannel: HostSessionMediaSender {
    typealias FrameWriteInterceptor = @Sendable (
        ChannelKind,
        Data,
        LoopbackWebSocketStream
    ) async throws(NetworkAdapterError) -> Void

    let sessionID: UUID

    private var sendTransport: TransportSession
    private var receiveTransport: TransportSession
    private let writeInterceptor: FrameWriteInterceptor
    private let writeTimeoutSeconds: TimeInterval

    private weak var owningArbiter: HostSessionArbiter?
    private var attachedStream: LoopbackWebSocketStream?
    private var mediaQueues = MediaLaneQueues()
    private var oldestVideoEnqueuedAt: ContinuousClock.Instant?
    private var waiter: CheckedContinuation<Void, Never>?
    private var bulkSpaceWaiters: [CheckedContinuation<Bool, Never>] = []
    private var writerTask: Task<Void, Never>?
    private var readerTask: Task<Void, Never>?
    private var isClosed = false
    private(set) var sentFrameCount: UInt64 = 0
    private var sentVideoFrameCount: UInt64 = 0

    var droppedFrameCount: UInt64 {
        mediaQueues.snapshot.droppedVideoFrames
    }

    var pendingFrameIsKeyframeForTesting: Bool {
        mediaQueues.pendingVideoIsKeyframe
    }

    init(
        sessionID: UUID,
        mediaTransport: TransportSession,
        writeTimeoutSeconds: TimeInterval = 15.0,
        writeInterceptor: @escaping FrameWriteInterceptor = { _, payload, stream throws(NetworkAdapterError) in
            try await stream.sendBinaryMessage(payload)
        }
    ) {
        self.sessionID = sessionID
        sendTransport = mediaTransport
        receiveTransport = mediaTransport
        self.writeTimeoutSeconds = max(0.05, writeTimeoutSeconds)
        self.writeInterceptor = writeInterceptor
    }

    func enqueueMediaFrame(_ frame: WireFrame) async {
        guard !isClosed else {
            return
        }
        if frame.channel == .bulk {
            await enqueueBulkFrameWithBackpressure(frame)
            return
        }
        let packet = frame.channel == .video ? try? VideoFramePacket.decode(frame.payload) : nil
        if let packet, mediaQueues.refuses(surfaceRevision: packet.surfaceRevision) {
            return
        }
        let outcome = mediaQueues.enqueue(frame, isKeyframe: packet?.isKeyframe == true)
        if frame.channel == .video {
            if outcome == .queued {
                oldestVideoEnqueuedAt = ContinuousClock.now
            } else if mediaQueues.snapshot.pendingVideoFrames == 0 {
                oldestVideoEnqueuedAt = nil
            }
        }
        if !mediaQueues.isEmpty {
            resumeWaiter()
        }
    }

    func endSurface(_ revision: UInt64) async {
        mediaQueues.endSurface(revision)
        if mediaQueues.snapshot.pendingVideoFrames == 0 {
            oldestVideoEnqueuedAt = nil
        }
    }

    func flushAudio() async {
        mediaQueues.flushAudio()
    }

    func congestionSample() async -> TunnelCongestionSample {
        let now = ContinuousClock.now
        let snapshot = mediaQueues.snapshot
        let age = oldestVideoEnqueuedAt.map { max(.zero, now - $0) }
        return TunnelCongestionSample(
            controlRTT: nil,
            pendingMediaFrames: snapshot.pendingVideoFrames,
            oldestUnwrittenMediaAge: age,
            droppedMediaFrames: snapshot.droppedVideoFrames,
            sentMediaFrames: sentVideoFrameCount,
            videoRecovery: Self.tunnelVideoRecovery(for: snapshot.videoLatch)
        )
    }

    func attach(
        stream: LoopbackWebSocketStream,
        boundTransport: TransportSession,
        arbiter: HostSessionArbiter
    ) {
        guard !isClosed, attachedStream == nil else {
            Task { await stream.close() }
            return
        }
        owningArbiter = arbiter
        sendTransport = boundTransport
        receiveTransport = boundTransport
        attachedStream = stream
        writerTask = Task {
            await self.runWriterLoop(on: stream)
        }
        readerTask = Task {
            await self.runReaderLoop(on: stream, arbiter: arbiter)
        }
        resumeWaiter()
    }

    func closeMedia() async {
        guard !isClosed else {
            return
        }
        isClosed = true
        mediaQueues.removeAll()
        oldestVideoEnqueuedAt = nil
        resumeWaiter()
        resumeAllBulkSpaceWaiters(false)
        let writer = writerTask
        let reader = readerTask
        writerTask = nil
        readerTask = nil
        writer?.cancel()
        reader?.cancel()
        let stream = attachedStream
        attachedStream = nil
        await stream?.close()
    }

    private func enqueueBulkFrameWithBackpressure(_ frame: WireFrame) async {
        while !isClosed, !Task.isCancelled {
            switch mediaQueues.enqueue(frame, isKeyframe: false) {
            case .queued:
                resumeWaiter()
                return
            case .bulkFull:
                let canContinue = await waitForBulkSpace()
                if !canContinue {
                    return
                }
            case .frameTooLarge, .notMediaChannel, .droppedVideoDelta, .droppedOldestAudio:
                return
            }
        }
    }

    private func handleFatalMediaError(_ cause: NetworkAdapterError) async {
        let arbiter = owningArbiter
        let id = sessionID
        await closeMedia()
        if let arbiter {
            Task {
                await arbiter.terminateSession(id, cause: cause)
            }
        }
    }

    private func runWriterLoop(on stream: LoopbackWebSocketStream) async {
        while !isClosed, !Task.isCancelled {
            guard let frame = await nextPendingFrame() else {
                break
            }
            let ciphertext: Data
            do {
                ciphertext = try sendTransport.encrypt(frame.encode())
            } catch {
                await handleFatalMediaError(.noise(error))
                return
            }
            let lifetime = CompositeSocketLifetime()
            lifetime.register(
                abort: { Task { await stream.close() } },
                waitForClosure: { await stream.close() }
            )
            let interceptor = writeInterceptor
            do throws(NetworkAdapterError) {
                try await withSocketDeadline(
                    deadlineFromNow(seconds: writeTimeoutSeconds),
                    lifetime: lifetime
                ) {
                    try await interceptor(frame.channel, ciphertext, stream)
                }
                sentFrameCount &+= 1
                if frame.channel == .video {
                    sentVideoFrameCount &+= 1
                }
            } catch {
                await handleFatalMediaError(error)
                return
            }
        }
    }

    private func runReaderLoop(on stream: LoopbackWebSocketStream, arbiter: HostSessionArbiter) async {
        while !isClosed, !Task.isCancelled {
            let ciphertext: Data
            do throws(NetworkAdapterError) {
                ciphertext = try await stream.readBinaryMessage()
            } catch {
                if !isClosed, !Task.isCancelled {
                    await handleFatalMediaError(error)
                }
                return
            }
            let plaintext: Data
            do {
                plaintext = try receiveTransport.decrypt(ciphertext)
            } catch {
                await handleFatalMediaError(.noise(error))
                return
            }
            let frame: WireFrame
            do throws(ProtocolError) {
                frame = try WireFrame.decode(plaintext)
            } catch {
                await handleFatalMediaError(.protocolViolation(error))
                return
            }
            do throws(NetworkAdapterError) {
                try await arbiter.dispatchIncomingMediaFrame(frame, sessionID: sessionID)
            } catch {
                await handleFatalMediaError(error)
                return
            }
        }
    }

    private func nextPendingFrame() async -> WireFrame? {
        while !isClosed, !Task.isCancelled {
            if let frame = mediaQueues.dequeue() {
                if frame.channel == .video {
                    oldestVideoEnqueuedAt = nil
                } else if frame.channel == .bulk {
                    resumeNextBulkSpaceWaiter()
                }
                return frame
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if isClosed || !mediaQueues.isEmpty {
                    continuation.resume()
                } else {
                    waiter = continuation
                }
            }
        }
        return nil
    }

    private func waitForBulkSpace() async -> Bool {
        await withCheckedContinuation { continuation in
            if isClosed || Task.isCancelled {
                continuation.resume(returning: false)
            } else {
                bulkSpaceWaiters.append(continuation)
            }
        }
    }

    private func resumeNextBulkSpaceWaiter() {
        if !bulkSpaceWaiters.isEmpty {
            bulkSpaceWaiters.removeFirst().resume(returning: true)
        }
    }

    private func resumeAllBulkSpaceWaiters(_ value: Bool) {
        let waiters = bulkSpaceWaiters
        bulkSpaceWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: value)
        }
    }

    private func resumeWaiter() {
        let pending = waiter
        waiter = nil
        pending?.resume()
    }

    private static func tunnelVideoRecovery(for latch: VideoLatch) -> TunnelVideoRecovery {
        switch latch {
        case .streaming:
            .streaming
        case .keyframeQueued:
            .keyframeOutstanding
        case .needsKeyframe:
            .needsKeyframe
        }
    }
}
