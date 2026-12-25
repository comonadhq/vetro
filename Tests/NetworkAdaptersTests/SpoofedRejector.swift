import Foundation
import Network
@testable import NetworkAdapters

struct SpoofedListener {
    let port: UInt16
    let listener: NWListener

    func cancel() {
        listener.cancel()
    }
}

func startSpoofedPlaintextQuicRejector(code: HandshakeRejectionCode) async throws -> SpoofedListener {
    let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.spoof-quic")
    let params = try makeHostQuicParameters()
    let listener = try NWListener(using: params, on: .any)
    let rejectBytes = try HandshakeServerResponse.rejected(code).encode()
    listener.newConnectionHandler = { connection in
        Task {
            try? await waitUntilConnectionReady(connection, queue: queue)
            let channel = QuicStreamChannel(connection: connection)
            _ = try? await channel.readExact(count: 3)
            try? await channel.sendRaw(rejectBytes)
            await channel.close()
        }
    }
    let port = try await startListenerAndAwaitPort(listener, queue: queue)
    return SpoofedListener(port: port, listener: listener)
}

func startSpoofedPlaintextWSSRejector(code: HandshakeRejectionCode) async throws -> SpoofedListener {
    let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.spoof-wss")
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let params = NWParameters(tls: nil, tcp: tcp)
    let listener = try NWListener(using: params, on: .any)
    let rejectBytes = try HandshakeServerResponse.rejected(code).encode()
    listener.newConnectionHandler = { connection in
        Task {
            try? await waitUntilConnectionReady(connection, queue: queue)
            let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
            if let req = try? await stream.readHTTPRequest(), let key = req.webSocketKey {
                try? await stream.sendRawBytes(WebSocketHTTPCodec.acceptResponse(forKey: key))
                _ = try? await stream.readBinaryMessage()
                try? await stream.sendBinaryMessage(rejectBytes)
            }
            await stream.close()
        }
    }
    let port = try await startListenerAndAwaitPort(listener, queue: queue)
    return SpoofedListener(port: port, listener: listener)
}
