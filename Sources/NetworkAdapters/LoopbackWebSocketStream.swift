import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization

actor LoopbackWebSocketStream {
    static let maxControlMessageBytes = ChannelKind.control.maxPayloadBytes
        + WireFrame.headerByteCount
        + CipherState.tagByteCount

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let maxFrameBytes: Int

    private var readBuffer = Data()
    private var isClosed = false
    private var disconnectHandler: (@Sendable () -> Void)?
    private var readAhead: Task<Result<Data, NetworkAdapterError>, Never>?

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
        guard let handler else {
            return
        }
        if isClosed {
            handler()
        } else if readAhead == nil {
            readAhead = Task { await readNextMessage(maxBytes: Self.maxControlMessageBytes) }
        }
    }

    func readHTTPRequest() async throws(NetworkAdapterError) -> WebSocketHTTPRequest {
        while true {
            if let endIndex = WebSocketHTTPCodec.headerEndIndex(in: readBuffer) {
                let headerBytes = Data(readBuffer[readBuffer.startIndex ..< endIndex])
                readBuffer.removeSubrange(readBuffer.startIndex ..< endIndex)
                return try WebSocketHTTPCodec.parseHTTPRequest(headerBytes)
            }
            let freeHeaderBytes = WebSocketHTTPCodec.maxHeaderBytes - readBuffer.count
            guard freeHeaderBytes > 0 else {
                throw .messageTooLarge(maxBytes: WebSocketHTTPCodec.maxHeaderBytes, actual: readBuffer.count + 1)
            }
            let chunk = try await receiveChunk(maxBytes: freeHeaderBytes)
            readBuffer.append(chunk)
        }
    }

    func sendRawBytes(_ data: Data) async throws(NetworkAdapterError) {
        _ = try await sendRawBytesIfAuthorized(data, performAuthorizedSubmit: nil)
    }

    func sendRawBytesIfAuthorized(
        _ data: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        guard !isClosed else {
            throw .connectionClosed
        }
        if Task.isCancelled {
            await close()
            throw .connectionClosed
        }
        let connection = connection
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        return
                    }
                    let submit = {
                        connection.send(content: data, completion: .contentProcessed { error in
                            if let error {
                                continuation.resume(throwing: error)
                            } else {
                                continuation.resume(returning: true)
                            }
                        })
                    }
                    let submitted = performAuthorizedSubmit?(submit) ?? {
                        submit()
                        return true
                    }()
                    if !submitted {
                        continuation.resume(returning: false)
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

    func sendBinaryMessage(_ payload: Data) async throws(NetworkAdapterError) {
        _ = try await sendBinaryMessageIfAuthorized(payload, performAuthorizedSubmit: nil)
    }

    func sendBinaryMessageIfAuthorized(
        _ payload: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        let encoded = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: payload)
        return try await sendRawBytesIfAuthorized(encoded, performAuthorizedSubmit: performAuthorizedSubmit)
    }

    func sendBinaryMessageSelected(
        _ performSelectionAndSubmit: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError) {
        guard !isClosed else {
            throw .connectionClosed
        }
        if Task.isCancelled {
            await close()
            throw .connectionClosed
        }
        let connection = connection
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        return
                    }
                    let submitted = Mutex(false)
                    let submitError = performSelectionAndSubmit { payload in
                        let encoded: Data
                        do throws(NetworkAdapterError) {
                            encoded = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: payload)
                        } catch {
                            return error
                        }
                        submitted.withLock { $0 = true }
                        connection.send(content: encoded, completion: .contentProcessed { error in
                            if let error {
                                continuation.resume(throwing: error)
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
                Task {
                    await self.close()
                }
            }
        } catch let error as NetworkAdapterError {
            await close()
            throw error
        } catch {
            await close()
            throw .connectionClosed
        }
    }

    func readBinaryMessage(maxBytes: Int? = nil) async throws(NetworkAdapterError) -> Data {
        let effectiveMaxBytes = min(maxBytes ?? maxFrameBytes, maxFrameBytes)
        guard let readAhead else {
            return try await assembleBinaryMessage(maxBytes: effectiveMaxBytes)
        }
        self.readAhead = nil
        let message = try await withTaskCancellationHandler {
            await readAhead.value
        } onCancel: {
            Task { await self.close() }
        }.get()
        guard message.count <= effectiveMaxBytes else {
            throw .messageTooLarge(maxBytes: effectiveMaxBytes, actual: message.count)
        }
        return message
    }

    private func readNextMessage(maxBytes: Int) async -> Result<Data, NetworkAdapterError> {
        do throws(NetworkAdapterError) {
            return try await .success(assembleBinaryMessage(maxBytes: maxBytes))
        } catch {
            await close()
            return .failure(error)
        }
    }

    private func assembleBinaryMessage(maxBytes effectiveMaxBytes: Int) async throws(NetworkAdapterError) -> Data {
        var assembled = Data()
        var isFragmented = false
        while true {
            let frame = try await readNextFrame(maxPayloadBytes: effectiveMaxBytes)
            if try await handleControlFrameIfNeeded(frame) {
                continue
            }
            if let complete = try appendDataFrame(
                frame,
                to: &assembled,
                isFragmented: &isFragmented,
                maxBytes: effectiveMaxBytes
            ) {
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
        isFragmented: inout Bool,
        maxBytes: Int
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
            guard nextSize <= maxBytes else {
                throw .messageTooLarge(maxBytes: maxBytes, actual: nextSize)
            }
            assembled.append(frame.payload)
            return frame.fin ? assembled : nil
        case .text, .close, .ping, .pong:
            throw .invalidHandshakeHeader
        }
    }

    func close() async {
        guard isClosed == false else { return }
        markClosedAndNotify()
        connection.cancel()
    }

    func closeWithFinalFrame(_ payload: Data) {
        guard isClosed == false else { return }
        markClosedAndNotify()
        guard var bytes = try? WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: payload),
              let closeFrame = try? WebSocketFrameCodec.encodeFrame(opcode: .close, payload: Data()) else {
            connection.cancel()
            return
        }
        bytes.append(closeFrame)
        connection.closeAfterFinalPayload(bytes)
    }

    func closeGracefully() async {
        guard !isClosed else {
            return
        }
        let closeFrame = try? WebSocketFrameCodec.encodeFrame(opcode: .close, payload: Data())
        markClosedAndNotify()
        await connection.sendFinalBytesAndDrainClose(closeFrame, budget: Self.gracefulCloseBudget)
    }

    func sendFinalRawBytesAndClose(_ data: Data) async {
        guard !isClosed else {
            return
        }
        markClosedAndNotify()
        await connection.sendFinalBytesAndDrainClose(data, budget: Self.httpRejectionCloseBudget)
    }

    private func readNextFrame(maxPayloadBytes: Int) async throws(NetworkAdapterError) -> WebSocketFrame {
        while true {
            if let decoded = try WebSocketFrameCodec.decodeNextFrame(
                from: &readBuffer,
                requireMasked: true,
                maxPayloadBytes: maxPayloadBytes
            ) {
                return decoded
            }
            let chunk = try await receiveChunk()
            readBuffer.append(chunk)
        }
    }
}

extension NWConnection {
    func closeAfterFinalPayload(_ payload: Data) {
        Task { await sendFinalBytesAndDrainClose(payload, budget: LoopbackWebSocketStream.gracefulCloseBudget) }
    }

    fileprivate func sendFinalBytesAndDrainClose(
        _ finalBytes: Data?,
        budget: LoopbackWebSocketStream.FinalCloseBudget
    ) async {
        if let finalBytes {
            let connection = self
            await LoopbackWebSocketStream.sendFinalPayloadAndDrain(
                budget: budget,
                abort: { connection.cancel() },
                send: { try await Self.sendFinalPayload(finalBytes, on: connection) },
                drain: { await Self.drainUntilPeerCloses(on: connection) }
            )
        }
        cancel()
    }

    private static func sendFinalPayload(_ payload: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: payload,
                contentContext: .finalMessage,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
    }

    private static func drainUntilPeerCloses(on connection: NWConnection) async {
        while !Task.isCancelled {
            let finished = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, isComplete, error in
                    continuation.resume(returning: isComplete || error != nil)
                }
            }
            if finished {
                return
            }
        }
    }
}

extension LoopbackWebSocketStream {
    private func receiveChunk(maxBytes: Int = 65536) async throws(NetworkAdapterError) -> Data {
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
                    connection.receive(
                        minimumIncompleteLength: 1,
                        maximumLength: maxBytes
                    ) { data, _, isComplete, error in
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

extension LoopbackWebSocketStream {
    enum FinalCloseBudget: Equatable, Sendable {
        case boundedTotal(seconds: TimeInterval)
        case sendThenDrain(sendSeconds: TimeInterval, drainSeconds: TimeInterval)
    }

    static let finalSendTimeoutSeconds: TimeInterval = 5.0
    static let finalDrainTimeoutSeconds: TimeInterval = 0.15
    static let gracefulCloseBudget: FinalCloseBudget = .boundedTotal(seconds: finalDrainTimeoutSeconds)
    static let httpRejectionCloseBudget: FinalCloseBudget = .sendThenDrain(
        sendSeconds: finalSendTimeoutSeconds,
        drainSeconds: finalDrainTimeoutSeconds
    )

    static func sendFinalPayloadAndDrain(
        budget: FinalCloseBudget,
        abort: @escaping @Sendable () -> Void,
        send: @escaping @Sendable () async throws -> Void,
        drain: @escaping @Sendable () async -> Void
    ) async {
        switch budget {
        case let .boundedTotal(seconds):
            let lifetime = CompositeSocketLifetime()
            lifetime.register(abort: abort)
            _ = try? await withSocketDeadline(deadlineFromNow(seconds: seconds), lifetime: lifetime) {
                try await send()
                await drain()
            }
        case let .sendThenDrain(sendSeconds, drainSeconds):
            let sendLifetime = CompositeSocketLifetime()
            sendLifetime.register(abort: abort)
            do {
                try await withSocketDeadline(deadlineFromNow(seconds: sendSeconds), lifetime: sendLifetime) {
                    try await send()
                }
            } catch {
                return
            }
            let drainLifetime = CompositeSocketLifetime()
            drainLifetime.register(abort: abort)
            _ = try? await withSocketDeadline(deadlineFromNow(seconds: drainSeconds), lifetime: drainLifetime) {
                await drain()
            }
        }
    }
}
