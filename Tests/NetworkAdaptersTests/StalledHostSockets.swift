import Foundation
import Network
import Testing
@testable import NetworkAdapters

struct StalledHostSockets {
    let raw: NWConnection
    let urlSession: URLSession
    let media: URLSessionWebSocketTask

    init(port: UInt16) async throws {
        raw = try NWConnection(host: .ipv4(.loopback), port: #require(NWEndpoint.Port(rawValue: port)), using: .tcp)
        try await waitUntilConnectionReady(raw, queue: DispatchQueue(label: "uk.co.comonad.vetro.test.stalled-raw"))
        urlSession = URLSession(configuration: .ephemeral)
        media = try urlSession.webSocketTask(with: #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/media")))
        media.resume()
    }

    func rawClientSeesClose() async -> Bool {
        let sawClose = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                raw.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, isComplete, error in
                    continuation.resume(returning: error != nil || isComplete || (data?.isEmpty ?? true))
                }
            }
        } onCancel: { raw.cancel() }
        return sawClose && !Task.isCancelled
    }

    func mediaClientSeesClose() async -> Bool {
        let sawClose = await withTaskCancellationHandler {
            await (try? media.receive()) == nil
        } onCancel: { media.cancel() }
        return sawClose && !Task.isCancelled
    }

    func cancel() {
        raw.cancel()
        urlSession.invalidateAndCancel()
    }
}

func trackedStreamEvents(of server: HostDualWebSocketServer) async -> AsyncStream<UUID> {
    let (events, continuation) = AsyncStream<UUID>.makeStream()
    await server.setStreamTrackedHook { continuation.yield($0) }
    return events
}

func waitUntilHostTracks(_ trackedStreams: AsyncStream<UUID>, streamCount: Int) async {
    for await _ in trackedStreams.prefix(streamCount) {}
}
