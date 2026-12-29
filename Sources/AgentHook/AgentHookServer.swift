import Darwin
import Foundation
import Synchronization

public final class AgentHookReply: Sendable {
    private let connection: UnixSocket
    private let isOver = Mutex(false)

    init(connection: UnixSocket) {
        self.connection = connection
    }

    public func send(_ answer: AgentHookAnswer) -> Bool {
        isOver.withLock { isOver in
            guard !isOver else {
                return false
            }
            isOver = true
            return !connection.isClosedByPeer && connection.write(Data([answer.rawValue]))
        }
    }

    public func respond(_ message: String) -> Bool {
        isOver.withLock { over in
            guard !over, let data = AgentHookFrame.encode(AgentHookRequest(folder: "result", command: message))
            else { return false }
            over = true
            return !connection.isClosedByPeer && connection.write(data)
        }
    }

    func close() {
        isOver.withLock { isOver in
            isOver = true
            connection.close()
        }
    }
}

public final class AgentHookServer: Sendable {
    public typealias Handler = @Sendable (AgentHookRequest, AgentHookReply) async -> Void

    public static let mostConnections = 4
    private static let headerBytes = 5
    private static let readTime = Duration.seconds(5)
    private static let answerTime = Duration.seconds(145)

    private struct State {
        var listener: (any DispatchSourceRead)?
        var connections: Set<Int32> = []
    }

    private let path: String
    public typealias DesktopHandler = @Sendable (DesktopTool, Data, DesktopClient?, AgentHookReply) async -> Void
    private let handler: Handler?
    private let desktop: DesktopHandler?
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.agent-hook", attributes: .concurrent)

    public init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
        desktop = nil
    }

    public init(path: String, desktop: @escaping DesktopHandler) {
        self.path = path
        handler = nil
        self.desktop = desktop
    }

    public func start() -> Bool {
        guard prepareFolder(), !isServed, let socket = UnixSocket.make() else {
            return false
        }
        unlink(path)
        guard socket.bind(to: path), chmod(path, 0o600) == 0, listen(socket.descriptor, 8) == 0 else {
            socket.close()
            return false
        }
        let listener = DispatchSource.makeReadSource(fileDescriptor: socket.descriptor, queue: queue)
        listener.setEventHandler { [weak self] in self?.accept(from: socket) }
        listener.setCancelHandler { socket.close() }
        state.withLock { $0.listener = listener }
        listener.resume()
        return true
    }

    public func stop() {
        state.withLock { state in
            guard let listener = state.listener else {
                return
            }
            state.listener = nil
            unlink(path)
            listener.cancel()
            state.connections.forEach { shutdown($0, SHUT_RDWR) }
        }
    }

    private var isServed: Bool {
        guard let probe = UnixSocket.make() else {
            return false
        }
        defer { probe.close() }
        return probe.connect(to: path)
    }

    private func prepareFolder() -> Bool {
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(
            atPath: folder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var info = stat()
        return lstat(folder, &info) == 0
            && (info.st_mode & S_IFMT) == S_IFDIR
            && info.st_uid == geteuid()
            && chmod(folder, 0o700) == 0
    }

    private func accept(from listener: UnixSocket) {
        guard let connection = listener.accept() else {
            return
        }
        guard takePlace(connection) else {
            _ = connection.write(Data([AgentHookAnswer.noDecision.rawValue]))
            connection.close()
            return
        }
        queue.async { [self] in serve(connection) }
    }

    private func takePlace(_ connection: UnixSocket) -> Bool {
        state.withLock { state in
            guard state.listener != nil, state.connections.count < Self.mostConnections else {
                return false
            }
            return state.connections.insert(connection.descriptor).inserted
        }
    }

    private func serve(_ connection: UnixSocket) {
        let reply = AgentHookReply(connection: connection)
        defer {
            _ = state.withLock { $0.connections.remove(connection.descriptor) }
            reply.close()
        }
        var ends: [Int32] = [0, 0]
        guard connection.isFromSameUser,
              let request = Self.readRequest(from: connection),
              pipe(&ends) == 0
        else {
            return
        }
        let finished = UnixSocket(descriptor: ends[0])
        let finish = UnixSocket(descriptor: ends[1])
        defer { finished.close() }
        let handler = handler
        let desktop = desktop
        let identity = desktop == nil ? nil : connection.verifiedPeer(helper: true)
        let work = Task {
            if let handler {
                await handler(request, reply)
            } else if let desktop, let peer = identity, let call = DesktopTool(request: request) {
                await desktop(call, peer, request.reportedClient, reply)
            }
            finish.close()
        }
        let ready = UnixSocket.wait(
            for: [finished.descriptor, connection.descriptor],
            until: .now + Self.answerTime
        )
        if ready != finished.descriptor {
            work.cancel()
        }
    }

    private static func readRequest(from connection: UnixSocket) -> AgentHookRequest? {
        guard let header = connection.read(headerBytes, within: readTime),
              let count = AgentHookFrame.bodyLength(header: header),
              let body = connection.read(count, within: readTime)
        else {
            return nil
        }
        return AgentHookFrame.decode(body: body)
    }
}
