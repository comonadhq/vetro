import CoreProtocol
import Foundation
import Network
import Testing
@testable import NetworkAdapters

@Suite("Limits before the Mac knows the phone", .loopbackNetwork, .timeLimit(.minutes(1)))
struct FirstMessageLimitTests {
    @Test("A request with no end stops at 16 KiB, also when it comes in one piece [control:http-request-limit]")
    func endlessRequestStopsAtTheLimit() async throws {
        let connection = try await OpenConnection.make()
        defer { connection.cancel() }
        let stream = connection.stream
        let request = Data("GET /v1/ws/control HTTP/1.1\r\nCookie: ".utf8) + Data(repeating: 0x61, count: 80000)
        try await ShortPowerDoSTestHelpers.sendRawData(request, on: connection.phone)

        let limit = WebSocketHTTPCodec.maxHeaderBytes
        await #expect(throws: NetworkAdapterError.messageTooLarge(maxBytes: limit, actual: limit + 1)) {
            _ = try await stream.readHTTPRequest()
        }
        await stream.close()
    }

    @Test("A phone that sends too much while the owner decides ends the question [control:approval-message-limit]")
    func largeMessageDuringTheQuestionEndsIt() async throws {
        let connection = try await OpenConnection.make()
        defer { connection.cancel() }
        let stream = connection.stream
        let left = AsyncStream<Void>.makeStream()
        await stream.setDisconnectHandler { left.continuation.yield() }
        try await ShortPowerDoSTestHelpers.sendRawData(
            ShortPowerDoSTestHelpers.makeTruncatedMaskedBinaryFrame(
                declaredLength: LoopbackWebSocketStream.maxControlMessageBytes + 1,
                bodyPrefix: Data([0x01])
            ),
            on: connection.phone
        )

        for await _ in left.stream {
            break
        }
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await stream.readBinaryMessage()
        }
    }

    @Test("The largest control message of a phone passes while the owner decides")
    func largestControlMessagePasses() async throws {
        let connection = try await OpenConnection.make()
        defer { connection.cancel() }
        let stream = connection.stream
        await stream.setDisconnectHandler {}
        let message = Data(repeating: 0x5A, count: LoopbackWebSocketStream.maxControlMessageBytes)
        try await ShortPowerDoSTestHelpers.sendRawData(
            WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: message, maskKey: [1, 2, 3, 4]),
            on: connection.phone
        )

        #expect(try await stream.readBinaryMessage() == message)
        await stream.close()
    }
}

private struct OpenConnection {
    let phone: NWConnection
    let stream: LoopbackWebSocketStream
    private let listener: NWListener

    static func make() async throws -> Self {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.first-message")
        let listener = try NWListener(using: .tcp, on: .any)
        let accepted = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { accepted.continuation.yield($0) }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        let phone = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: port)
        for await connection in accepted.stream {
            try await waitUntilConnectionReady(connection, queue: queue)
            let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
            return Self(phone: phone, stream: stream, listener: listener)
        }
        throw NetworkAdapterError.connectionClosed
    }

    func cancel() {
        phone.cancel()
        listener.cancel()
    }
}
