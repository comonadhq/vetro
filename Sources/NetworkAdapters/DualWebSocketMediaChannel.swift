import CoreProtocol
import CryptoNoise
import Foundation

actor DualWebSocketMediaChannel: HostSessionMediaSender {
    typealias FrameWriteInterceptor = @Sendable (
        Data,
        LoopbackWebSocketStream
    ) async throws(NetworkAdapterError) -> Void

    private struct QueuedMediaFrame {
        let frame: WireFrame
        let isKeyframe: Bool
        let enqueuedAt: ContinuousClock.Instant
        let gapEpoch: UInt64
    }

    let sessionID: UUID

    private var sendTransport: TransportSession
    private var receiveTransport: TransportSession
    private let writeInterceptor: FrameWriteInterceptor
    private let writeTimeoutSeconds: TimeInterval

    private weak var owningArbiter: HostSessionArbiter?
    private var attachedStream: LoopbackWebSocketStream?
    private var pendingFrame: QueuedMediaFrame?
    private var waiter: CheckedContinuation<Void, Never>?
    private var writerTask: Task<Void, Never>?
    private var readerTask: Task<Void, Never>?
    private var isClosed = false
    private var gapEpoch: UInt64 = 0
    private var recoveryState: TunnelVideoRecovery = .streaming
    private(set) var droppedFrameCount: UInt64 = 0
    private(set) var sentFrameCount: UInt64 = 0

    var pendingFrameIsKeyframeForTesting: Bool {
        pendingFrame?.isKeyframe ?? false
    }

    init(
        sessionID: UUID,
        mediaTransport: TransportSession,
        writeTimeoutSeconds: TimeInterval = 15.0,
        writeInterceptor: @escaping FrameWriteInterceptor = { payload, stream throws(NetworkAdapterError) in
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
        let isVideo = frame.channel == .video
        let isKeyframe = isVideo ? Self.isVideoKeyframe(frame) : false
        let now = ContinuousClock.now

        if isVideo {
            enqueueVideoFrame(frame, isKeyframe: isKeyframe, now: now)
        } else {
            if pendingFrame != nil {
                droppedFrameCount &+= 1
            }
            pendingFrame = QueuedMediaFrame(
                frame: frame,
                isKeyframe: false,
                enqueuedAt: now,
                gapEpoch: gapEpoch
            )
            resumeWaiter()
        }
    }

    private func enqueueVideoFrame(_ frame: WireFrame, isKeyframe: Bool, now: ContinuousClock.Instant) {
        if isKeyframe {
            if pendingFrame != nil {
                droppedFrameCount &+= 1
            }
            pendingFrame = QueuedMediaFrame(
                frame: frame,
                isKeyframe: true,
                enqueuedAt: now,
                gapEpoch: gapEpoch
            )
            recoveryState = .keyframeOutstanding
            resumeWaiter()
            return
        }

        if let existing = pendingFrame {
            gapEpoch &+= 1
            if existing.isKeyframe {
                droppedFrameCount &+= 1
                recoveryState = .needsKeyframe
                return
            }
            droppedFrameCount &+= 2
            pendingFrame = nil
            recoveryState = .needsKeyframe
            return
        }

        if recoveryState != .streaming {
            droppedFrameCount &+= 1
            gapEpoch &+= 1
            recoveryState = .needsKeyframe
            return
        }

        pendingFrame = QueuedMediaFrame(
            frame: frame,
            isKeyframe: false,
            enqueuedAt: now,
            gapEpoch: gapEpoch
        )
        resumeWaiter()
    }

    func congestionSample() async -> TunnelCongestionSample {
        let now = ContinuousClock.now
        let pendingCount = pendingFrame == nil ? 0 : 1
        let age = pendingFrame.map { max(.zero, now - $0.enqueuedAt) }
        return TunnelCongestionSample(
            controlRTT: nil,
            pendingMediaFrames: pendingCount,
            oldestUnwrittenMediaAge: age,
            droppedMediaFrames: droppedFrameCount,
            sentMediaFrames: sentFrameCount,
            videoRecovery: recoveryState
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
        pendingFrame = nil
        resumeWaiter()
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
            guard let item = await nextPendingFrame() else {
                break
            }
            let ciphertext: Data
            do {
                ciphertext = try sendTransport.encrypt(item.frame.encode())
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
                    try await interceptor(ciphertext, stream)
                }
                sentFrameCount &+= 1
                if item.isKeyframe, item.gapEpoch == gapEpoch {
                    recoveryState = .streaming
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

    private func nextPendingFrame() async -> QueuedMediaFrame? {
        while !isClosed, !Task.isCancelled {
            if let item = pendingFrame {
                pendingFrame = nil
                return item
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if isClosed || pendingFrame != nil {
                    continuation.resume()
                } else {
                    waiter = continuation
                }
            }
        }
        return nil
    }

    private func resumeWaiter() {
        let pending = waiter
        waiter = nil
        pending?.resume()
    }

    private static func isVideoKeyframe(_ frame: WireFrame) -> Bool {
        guard frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) else {
            return false
        }
        return packet.isKeyframe
    }
}
