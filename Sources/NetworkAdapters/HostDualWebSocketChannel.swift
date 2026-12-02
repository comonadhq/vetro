import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization

actor LoopbackWebSocketStream {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let maxFrameBytes: Int

    private var readBuffer = Data()
    private var isClosed = false
    private var disconnectHandler: (@Sendable () -> Void)?

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        maxFrameBytes: Int = WebSocketFrameCodec.defaultMaxFrameBytes
    ) {
        self.connection = connection
        self.queue = queue
        self.maxFrameBytes = maxFrameBytes
    }

    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) {
        disconnectHandler = handler
        if isClosed, let handler {
            handler()
        }
    }

    func readHTTPRequest() async throws(NetworkAdapterError) -> WebSocketHTTPRequest {
        while true {
            if let endIndex = WebSocketHTTPCodec.headerEndIndex(in: readBuffer) {
                let headerBytes = Data(readBuffer[readBuffer.startIndex ..< endIndex])
                readBuffer.removeSubrange(readBuffer.startIndex ..< endIndex)
                return try WebSocketHTTPCodec.parseHTTPRequest(headerBytes)
            }
            if readBuffer.count > WebSocketHTTPCodec.maxHeaderBytes {
                throw .messageTooLarge(maxBytes: WebSocketHTTPCodec.maxHeaderBytes, actual: readBuffer.count)
            }
            let chunk = try await receiveChunk()
            readBuffer.append(chunk)
        }
    }

    func sendRawBytes(_ data: Data) async throws(NetworkAdapterError) {
        guard !isClosed else {
            throw .connectionClosed
        }
        if Task.isCancelled {
            await close()
            throw .connectionClosed
        }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        return
                    }
                    connection.send(content: data, completion: .contentProcessed { error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(returning: ())
                        }
                    })
                }
            } onCancel: {
                Task {
                    await self.close()
                }
            }
        } catch {
            await close()
            throw .connectionClosed
        }
    }

    func sendBinaryMessage(_ payload: Data) async throws(NetworkAdapterError) {
        let encoded = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: payload)
        try await sendRawBytes(encoded)
    }

    func readBinaryMessage() async throws(NetworkAdapterError) -> Data {
        var assembled = Data()
        var isFragmented = false
        while true {
            let frame = try await readNextFrame()
            if try await handleControlFrameIfNeeded(frame) {
                continue
            }
            if let complete = try appendDataFrame(frame, to: &assembled, isFragmented: &isFragmented) {
                return complete
            }
        }
    }

    private func handleControlFrameIfNeeded(_ frame: WebSocketFrame) async throws(NetworkAdapterError) -> Bool {
        switch frame.opcode {
        case .ping:
            let pong = try WebSocketFrameCodec.encodeFrame(opcode: .pong, payload: frame.payload)
            try? await sendRawBytes(pong)
            return true
        case .pong:
            return true
        case .close:
            if !isClosed, let closeAck = try? WebSocketFrameCodec.encodeFrame(opcode: .close, payload: Data()) {
                try? await sendRawBytes(closeAck)
            }
            await close()
            throw .connectionClosed
        case .text, .binary, .continuation:
            return false
        }
    }

    private func appendDataFrame(
        _ frame: WebSocketFrame,
        to assembled: inout Data,
        isFragmented: inout Bool
    ) throws(NetworkAdapterError) -> Data? {
        switch frame.opcode {
        case .binary:
            guard !isFragmented else {
                throw .invalidHandshakeHeader
            }
            if frame.fin {
                return frame.payload
            }
            assembled = frame.payload
            isFragmented = true
            return nil
        case .continuation:
            guard isFragmented else {
                throw .invalidHandshakeHeader
            }
            let nextSize = assembled.count + frame.payload.count
            guard nextSize <= maxFrameBytes else {
                throw .messageTooLarge(maxBytes: maxFrameBytes, actual: nextSize)
            }
            assembled.append(frame.payload)
            return frame.fin ? assembled : nil
        case .text, .close, .ping, .pong:
            throw .invalidHandshakeHeader
        }
    }

    func close() async {
        guard !isClosed else {
            return
        }
        markClosedAndNotify()
        connection.cancel()
    }

    private func readNextFrame() async throws(NetworkAdapterError) -> WebSocketFrame {
        while true {
            if let decoded = try WebSocketFrameCodec.decodeNextFrame(
                from: &readBuffer,
                requireMasked: true,
                maxPayloadBytes: maxFrameBytes
            ) {
                return decoded
            }
            let chunk = try await receiveChunk()
            readBuffer.append(chunk)
        }
    }

    private func receiveChunk() async throws(NetworkAdapterError) -> Data {
        guard !isClosed else {
            throw .connectionClosed
        }
        if Task.isCancelled {
            await close()
            throw .connectionClosed
        }
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        return
                    }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let data, !data.isEmpty {
                            continuation.resume(returning: data)
                        } else if isComplete {
                            continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        } else {
                            continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        }
                    }
                }
            } onCancel: {
                Task {
                    await self.close()
                }
            }
        } catch {
            await close()
            throw .connectionClosed
        }
    }

    private func markClosedAndNotify() {
        guard !isClosed else {
            return
        }
        isClosed = true
        let handler = disconnectHandler
        disconnectHandler = nil
        handler?()
    }
}

final class DualWebSocketControlChannel: HostSessionWireChannel {
    private let stream: LoopbackWebSocketStream

    init(stream: LoopbackWebSocketStream) {
        self.stream = stream
    }

    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        try await stream.sendBinaryMessage(data)
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        try await stream.readBinaryMessage()
    }

    func sendEncryptedFrame(_ ciphertext: Data) async throws(NetworkAdapterError) {
        try await stream.sendBinaryMessage(ciphertext)
    }

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        try await stream.readBinaryMessage()
    }

    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) async {
        await stream.setDisconnectHandler(handler)
    }

    func close() async {
        await stream.close()
    }
}

actor DualWebSocketMediaChannel: HostSessionMediaSender {
    typealias FrameWriteInterceptor = @Sendable (
        Data,
        LoopbackWebSocketStream
    ) async throws(NetworkAdapterError) -> Void

    let sessionID: UUID

    private var sendTransport: TransportSession
    private var receiveTransport: TransportSession
    private let writeInterceptor: FrameWriteInterceptor

    private var attachedStream: LoopbackWebSocketStream?
    private var pendingFrame: WireFrame?
    private var waiter: CheckedContinuation<Void, Never>?
    private var writerTask: Task<Void, Never>?
    private var readerTask: Task<Void, Never>?
    private var isClosed = false
    private(set) var droppedFrameCount: UInt64 = 0
    private(set) var sentFrameCount: UInt64 = 0

    init(
        sessionID: UUID,
        mediaTransport: TransportSession,
        writeInterceptor: @escaping FrameWriteInterceptor = { payload, stream throws(NetworkAdapterError) in
            try await stream.sendBinaryMessage(payload)
        }
    ) {
        self.sessionID = sessionID
        sendTransport = mediaTransport
        receiveTransport = mediaTransport
        self.writeInterceptor = writeInterceptor
    }

    func enqueueMediaFrame(_ frame: WireFrame) async {
        guard !isClosed else {
            return
        }
        if pendingFrame != nil {
            droppedFrameCount &+= 1
        }
        pendingFrame = frame
        resumeWaiter()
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
        writerTask?.cancel()
        readerTask?.cancel()
        writerTask = nil
        readerTask = nil
        let stream = attachedStream
        attachedStream = nil
        await stream?.close()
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
                await closeMedia()
                return
            }
            do throws(NetworkAdapterError) {
                try await writeInterceptor(ciphertext, stream)
                sentFrameCount &+= 1
            } catch {
                await closeMedia()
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
                return
            }
            let plaintext: Data
            do {
                plaintext = try receiveTransport.decrypt(ciphertext)
            } catch {
                await closeMedia()
                return
            }
            let frame: WireFrame
            do throws(ProtocolError) {
                frame = try WireFrame.decode(plaintext)
            } catch {
                await closeMedia()
                return
            }
            do throws(NetworkAdapterError) {
                try await arbiter.dispatchIncomingMediaFrame(frame, sessionID: sessionID)
            } catch {
                await closeMedia()
                return
            }
        }
    }

    private func nextPendingFrame() async -> WireFrame? {
        while !isClosed, !Task.isCancelled {
            if let frame = pendingFrame {
                pendingFrame = nil
                return frame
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
}
