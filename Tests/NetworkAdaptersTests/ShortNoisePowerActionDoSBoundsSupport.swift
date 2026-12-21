import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

final class EntryCounterLatch: Sendable {
    private struct State {
        var entries = 0
        var released = false
        var entryWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
        var holdWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var entryCount: Int {
        state.withLock { $0.entries }
    }

    func recordEntryAndWait() async {
        let shouldWait: Bool = state.withLock { current in
            current.entries += 1
            let satisfied = current.entryWaiters.filter { current.entries >= $0.target }
            current.entryWaiters.removeAll { current.entries >= $0.target }
            for waiter in satisfied {
                waiter.continuation.resume()
            }
            return !current.released
        }
        guard shouldWait else {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = state.withLock { current in
                if current.released {
                    return true
                }
                current.holdWaiters.append(continuation)
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
    }

    func recordEntryOnly() {
        let waiters: [CheckedContinuation<Void, Never>] = state.withLock { current in
            current.entries += 1
            let satisfied = current.entryWaiters.filter { current.entries >= $0.target }
            current.entryWaiters.removeAll { current.entries >= $0.target }
            return satisfied.map(\.continuation)
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    func waitForEntries(_ target: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = state.withLock { current in
                if current.entries >= target || current.released {
                    return true
                }
                current.entryWaiters.append((target: target, continuation: continuation))
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
    }

    func release() {
        let waiters: ([CheckedContinuation<Void, Never>], [CheckedContinuation<Void, Never>]) = state.withLock {
            $0.released = true
            let holds = $0.holdWaiters
            $0.holdWaiters.removeAll()
            let entries = $0.entryWaiters.map(\.continuation)
            $0.entryWaiters.removeAll()
            return (holds, entries)
        }
        for waiter in waiters.0 {
            waiter.resume()
        }
        for waiter in waiters.1 {
            waiter.resume()
        }
    }
}

final class UnusedPowerActionWireChannel: HostSessionWireChannel {
    func sendHandshakeBytes(_: Data) async throws(NetworkAdapterError) {}

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func sendEncryptedFrame(
        _: Data,
        performAuthorizedSubmit _: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        false
    }

    func sendSelectedEncryptedFrame(
        _: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError) {}

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {}
}

enum ShortPowerDoSTestHelpers {
    static func makeRawPowerActionWireMessage(noiseMessage1: Data) -> Data {
        var wire = Data([HandshakeWireMode.powerAction.rawValue])
        wire.append(contentsOf: bigEndianUInt16(UInt16(noiseMessage1.count)))
        wire.append(noiseMessage1)
        return wire
    }

    static func makeTruncatedMaskedBinaryFrame(declaredLength: Int, bodyPrefix: Data) -> Data {
        var data = Data()
        data.append(0x82)
        if declaredLength <= 125 {
            data.append(0x80 | UInt8(declaredLength))
        } else if declaredLength <= Int(UInt16.max) {
            data.append(0x80 | 126)
            data.append(contentsOf: bigEndianUInt16(UInt16(declaredLength)))
        } else {
            data.append(0x80 | 127)
            let len64 = UInt64(declaredLength)
            for shift in stride(from: 56, through: 0, by: -8) {
                data.append(UInt8((len64 >> shift) & 0xFF))
            }
        }
        let mask: [UInt8] = [0xAA, 0x55, 0xCC, 0x33]
        data.append(contentsOf: mask)
        var masked = bodyPrefix
        for index in masked.indices {
            masked[index] ^= mask[index & 3]
        }
        data.append(masked)
        return data
    }

    static func openRawLoopbackTCP(port: UInt16, timeoutSeconds: TimeInterval = 2.0) async throws -> NWConnection {
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let conn = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: nwPort),
            using: NWParameters(tls: nil, tcp: tcp)
        )
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.tcp")
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { conn.cancel() })
        try await withSocketDeadline(deadlineFromNow(seconds: timeoutSeconds), lifetime: lifetime) {
            try await waitUntilConnectionReady(conn, queue: queue)
        }
        return conn
    }

    static func openUpgradedLoopbackWebSocket(port: UInt16, path: String) async throws -> NWConnection {
        let conn = try await openRawLoopbackTCP(port: port)
        let key = Data(repeating: 0x2A, count: 16).base64EncodedString()
        let request = [
            "GET \(path) HTTP/1.1",
            "Host: 127.0.0.1:\(port)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
            "",
            ""
        ].joined(separator: "\r\n")
        try await sendRawData(Data(request.utf8), on: conn)
        var buffer = Data()
        let terminator = Data("\r\n\r\n".utf8)
        while buffer.range(of: terminator) == nil {
            let chunk = try await receiveChunk(on: conn, timeoutSeconds: 2.0)
            guard !chunk.isEmpty else {
                throw NetworkAdapterError.connectionClosed
            }
            buffer.append(chunk)
        }
        return conn
    }

    static func sendRawData(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    static func receiveChunk(on connection: NWConnection, timeoutSeconds: TimeInterval) async throws -> Data {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { connection.cancel() })
        return try await withSocketDeadline(deadlineFromNow(seconds: timeoutSeconds), lifetime: lifetime) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(returning: Data())
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
        }
    }

    static func receiveSingleServerWebSocketFrame(
        on connection: NWConnection,
        timeoutSeconds: TimeInterval
    ) async throws -> WebSocketFrame {
        var buffer = Data()
        while true {
            if let frame = try WebSocketFrameCodec.decodeNextFrame(from: &buffer, requireMasked: false) {
                return frame
            }
            let chunk = try await receiveChunk(on: connection, timeoutSeconds: timeoutSeconds)
            guard !chunk.isEmpty else {
                throw NetworkAdapterError.connectionClosed
            }
            buffer.append(chunk)
        }
    }

    static func waitForQuicCloseOrRejection(on channel: QuicStreamChannel, timeoutSeconds: TimeInterval) async -> Bool {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await channel.close() } })
        do {
            let finalResponse = try await withSocketDeadline(
                deadlineFromNow(seconds: timeoutSeconds),
                lifetime: lifetime
            ) {
                try await HandshakeFinalResponse.read(from: channel)
            }
            switch finalResponse {
            case .rejected(.authenticationFailed):
                return true
            case .ready, .authenticatedRejection, .rejected:
                return false
            }
        } catch {
            switch error {
            case .connectionClosed, .connectionFailed:
                return true
            default:
                return false
            }
        }
    }

    static func waitForRejectionOrEOF(on connection: NWConnection, timeoutSeconds: TimeInterval) async -> Bool {
        let deadline = deadlineFromNow(seconds: timeoutSeconds)
        var buffer = Data()
        while true {
            do {
                if let frame = try WebSocketFrameCodec.decodeNextFrame(from: &buffer, requireMasked: false) {
                    if frame.opcode == .close {
                        return true
                    }
                    guard frame.opcode == .binary else {
                        return false
                    }
                    return frame.payload == Data([HandshakeRejectionCode.authenticationFailed.rawValue])
                        || frame.payload == Data([HandshakeRejectionCode.dualWebSocketMediaBindFailed.rawValue])
                }
            } catch {
                return false
            }
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else {
                return false
            }
            let remainingSeconds = Double(remaining.components.seconds)
                + Double(remaining.components.attoseconds) / 1_000_000_000_000_000_000.0
            do {
                let chunk = try await receiveChunk(on: connection, timeoutSeconds: max(0.01, remainingSeconds))
                if chunk.isEmpty {
                    return true
                }
                buffer.append(chunk)
            } catch let error as NetworkAdapterError {
                switch error {
                case .connectionClosed, .connectionFailed:
                    return true
                default:
                    return false
                }
            } catch {
                return true
            }
        }
    }

    static func waitForTCPEOF(on connection: NWConnection, timeoutSeconds: TimeInterval) async -> Bool {
        do {
            let chunk = try await receiveChunk(on: connection, timeoutSeconds: timeoutSeconds)
            return chunk.isEmpty
        } catch let error as NetworkAdapterError {
            return error != .requestTimedOut
        } catch {
            return true
        }
    }

    static func waitUntil(timeoutSeconds: TimeInterval, predicate: @Sendable () async -> Bool) async -> Bool {
        let deadline = deadlineFromNow(seconds: timeoutSeconds)
        while ContinuousClock.now < deadline {
            if await predicate() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await predicate()
    }

    static func probeExcessTCPRejectedImmediately(port: UInt16, timeoutSeconds: TimeInterval = 1.5) async -> Bool {
        do {
            let excessTCP = try await openRawLoopbackTCP(port: port, timeoutSeconds: timeoutSeconds)
            defer { excessTCP.cancel() }
            return await waitForTCPEOF(on: excessTCP, timeoutSeconds: timeoutSeconds)
        } catch let error as NetworkAdapterError {
            return error != .requestTimedOut
        } catch {
            return true
        }
    }
}

extension ShortPowerDoSTestHelpers {
    static func verifyRejectedConnectionWasCancelledUnstarted(
        _ connection: NWConnection,
        timeoutSeconds: TimeInterval = 1.0
    ) async -> Bool {
        guard case .setup = connection.state else {
            return false
        }
        if connection.currentPath == nil {
            return true
        }
        let probeQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.cancelprobe")
        let lifetime = CompositeSocketLifetime()
        do {
            return try await withSocketDeadline(
                deadlineFromNow(seconds: timeoutSeconds),
                lifetime: lifetime
            ) {
                await awaitDirectCancelledTransition(on: connection, queue: probeQueue, lifetime: lifetime)
            }
        } catch {
            return false
        }
    }

    private static func awaitDirectCancelledTransition(
        on connection: NWConnection,
        queue: DispatchQueue,
        lifetime: CompositeSocketLifetime
    ) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let state = Mutex<(resumed: Bool, watcher: Task<Void, Never>?)>((false, nil))
            let finish: @Sendable (Bool) -> Void = { value in
                let result: (shouldResume: Bool, watcher: Task<Void, Never>?) = state.withLock { box in
                    guard !box.resumed else { return (false, nil) }
                    box.resumed = true
                    let task = box.watcher
                    box.watcher = nil
                    return (true, task)
                }
                result.watcher?.cancel()
                guard result.shouldResume else { return }
                connection.stateUpdateHandler = nil
                continuation.resume(returning: value)
            }
            lifetime.register(abort: {
                finish(false)
                connection.forceCancel()
            })
            guard !state.withLock({ $0.resumed }) else {
                return
            }
            installCancelProbeCallbacks(on: connection, finish: finish)
            connection.start(queue: queue)
            let watcher = Task {
                while !Task.isCancelled {
                    if connection.currentPath == nil, case .setup = connection.state {
                        finish(true)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            let cancelWatcher = state.withLock { box -> Bool in
                if box.resumed { return true }
                box.watcher = watcher
                return false
            }
            if cancelWatcher {
                watcher.cancel()
            }
        }
    }

    private static func installCancelProbeCallbacks(
        on connection: NWConnection,
        finish: @escaping @Sendable (Bool) -> Void
    ) {
        connection.stateUpdateHandler = { state in
            switch state {
            case .cancelled:
                finish(true)
            case .preparing, .ready:
                finish(false)
                connection.forceCancel()
            case .failed:
                finish(false)
            case .setup, .waiting:
                break
            @unknown default:
                break
            }
        }
        connection.send(content: Data([0x01]), isComplete: true, completion: .contentProcessed { error in
            if case .posix(.ECANCELED) = error {
                finish(true)
            } else {
                finish(false)
                connection.forceCancel()
            }
        })
    }
}
