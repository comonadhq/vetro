import Foundation
import Network
import Testing
@testable import NetworkAdapters

struct StalledHostSockets {
    let raw: NWConnection
    let urlSession: URLSession
    let media: URLSessionWebSocketTask
    let mediaOpened: AsyncStream<Bool>

    init(port: UInt16) async throws {
        raw = try NWConnection(host: .ipv4(.loopback), port: #require(NWEndpoint.Port(rawValue: port)), using: .tcp)
        try await waitUntilConnectionReady(raw, queue: DispatchQueue(label: "uk.co.comonad.vetro.test.stalled-raw"))
        let openObserver = WebSocketOpenObserver()
        mediaOpened = openObserver.opened
        urlSession = URLSession(configuration: loopbackTestSessionConfig(), delegate: openObserver, delegateQueue: nil)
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

    func mediaClientUpgraded() async -> Bool {
        for await didOpen in mediaOpened {
            return didOpen
        }
        return false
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

private final class WebSocketOpenObserver: NSObject, URLSessionWebSocketDelegate, Sendable {
    let opened: AsyncStream<Bool>
    private let continuation: AsyncStream<Bool>.Continuation

    override init() {
        let events = AsyncStream<Bool>.makeStream()
        opened = events.stream
        continuation = events.continuation
        super.init()
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        continuation.yield(true)
        continuation.finish()
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError _: (any Error)?) {
        continuation.yield(false)
        continuation.finish()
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
