import Darwin
import Foundation
import Synchronization

final class DesktopExchange: Sendable {
    let token: Data
    private struct State {
        var socket: UnixSocket?
        var cancelled = false
        var silent = false
    }

    private let state = Mutex(State())

    init(_ token: Data) { self.token = token }

    func attach(_ socket: UnixSocket) -> Bool {
        state.withLock {
            guard !$0.cancelled else { return false }
            $0.socket = socket
            return true
        }
    }

    func detach() { state.withLock { $0.socket = nil } }

    var cancelled: Bool { state.withLock { $0.cancelled } }

    var silent: Bool { state.withLock { $0.silent } }

    func cancel(silent: Bool = true) {
        state.withLock {
            $0.silent = $0.silent || silent
            $0.cancelled = true
            if let socket = $0.socket { shutdown(socket.descriptor, SHUT_RDWR) }
        }
    }
}

public struct DesktopToolStream {
    private var protocolState = DesktopToolSession()
    private let worker: Worker

    public init(path: String, write: @escaping @Sendable (Data) -> Void) {
        self.init(write: write) { request, exchange in exchange.call(request, at: path) }
    }

    typealias Call = @Sendable (AgentHookRequest, DesktopExchange) -> String?

    init(write: @escaping @Sendable (Data) -> Void, call: @escaping Call) {
        worker = Worker(write: write, call: call)
    }

    public mutating func receive(_ line: Data) {
        let worker = worker
        if let result = protocolState.receive(line, cancel: worker.cancel, send: worker.send) {
            worker.emit(result)
        }
    }

    public func close() { worker.cancel(nil) }

    final class Worker: Sendable {
        private let active = Mutex<DesktopExchange?>(nil)
        private let output: Mutex<@Sendable (Data) -> Void>
        private let call: Call
        private let queue = DispatchQueue(label: "uk.co.comonad.vetro.desktop.requests")

        init(write: @escaping @Sendable (Data) -> Void, call: @escaping Call) {
            output = Mutex(write)
            self.call = call
        }

        func emit(_ result: Data) { output.withLock { $0(result) } }

        func cancel(_ token: Data?) {
            active.withLock { current in
                if token == nil || token == current?.token { current?.cancel() }
            }
        }

        func send(_ request: AgentHookRequest, token: Data) -> Data? {
            let next = DesktopExchange(token)
            let busy = active.withLock { current in
                if let current {
                    if request.folder == "stop" { current.cancel(silent: false) }
                    return true
                }
                current = next
                return false
            }
            if busy {
                let message = request.folder == "stop" ? "Cancellation requested." : "Stopped. Another step is pending."
                return DesktopToolSession.response(token, message, for: request)
            }
            queue.async { [self] in
                let value = next.cancelled ? nil : call(request, next)
                active.withLock { $0 = nil }
                let message = next.cancelled ? "Stopped. Check the app for changes." : value
                if !next.silent, let response = DesktopToolSession.response(token, message, for: request) {
                    emit(response)
                }
            }
            return nil
        }
    }
}
