import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Dual-WSS Connection Tracking, Handshake Deadlines, and Inbound Queueing", .serialized, .timeLimit(.minutes(1)))
struct DualWebSocketHardeningTests {
    @Test("Tunnel shutdown closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets")
    func shutdownClosesStalledPreUpgradeAndMediaSockets() async throws {
        let server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore()
        )
        let port = try await server.listen(port: 0)

        let rawClient = try NWConnection(
            host: .ipv4(.loopback),
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        let clientQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.s9")
        try await waitUntilConnectionReady(rawClient, queue: clientQueue)
        defer { rawClient.cancel() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let mediaURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/media"))
        let mediaWS = session.webSocketTask(with: mediaURL)
        mediaWS.resume()

        try await Task.sleep(for: .milliseconds(100))
        await server.stop()

        let rawClosed = await didReceiveEOFOrError(on: rawClient, timeoutSeconds: 0.5)
        let mediaClosed = await didWebSocketClose(mediaWS, timeoutSeconds: 0.5)
        #expect(rawClosed)
        #expect(mediaClosed)
        #expect(await server.inFlightStreams.isEmpty)
    }

    @Test("Handshake deadline closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets automatically")
    func handshakeDeadlineClosesStalledPreUpgradeAndMediaSockets() async throws {
        let server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            handshakeTimeoutSeconds: 0.2
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let rawClient = try NWConnection(
            host: .ipv4(.loopback),
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        let clientQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.s9.deadline")
        try await waitUntilConnectionReady(rawClient, queue: clientQueue)
        defer { rawClient.cancel() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let mediaURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/media"))
        let mediaWS = session.webSocketTask(with: mediaURL)
        mediaWS.resume()

        let rawClosed = await didReceiveEOFOrError(on: rawClient, timeoutSeconds: 1.0)
        let mediaClosed = await didWebSocketClose(mediaWS, timeoutSeconds: 1.0)
        #expect(rawClosed)
        #expect(mediaClosed)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await server.inFlightStreams.isEmpty)
    }
}

private func didReceiveEOFOrError(on connection: NWConnection, timeoutSeconds: TimeInterval) async -> Bool {
    do {
        return try await runWithTimeout(seconds: timeoutSeconds) {
            await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, isComplete, error in
                    continuation.resume(returning: error != nil || isComplete || (data?.isEmpty ?? true))
                }
            }
        }
    } catch {
        return false
    }
}

private func didWebSocketClose(_ task: URLSessionWebSocketTask, timeoutSeconds: TimeInterval) async -> Bool {
    do {
        return try await runWithTimeout(seconds: timeoutSeconds) {
            do {
                _ = try await task.receive()
                return false
            } catch {
                return true
            }
        }
    } catch {
        return false
    }
}
