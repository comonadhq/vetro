import Darwin
import Foundation
import Synchronization
import TransportCore

public struct ResolvedDialTarget: Equatable, Sendable {
    public let effectiveRoute: TransportRoute
    public let dialHosts: [String]
    public let port: UInt16

    public init(effectiveRoute: TransportRoute, dialHosts: [String], port: UInt16) {
        self.effectiveRoute = effectiveRoute
        self.dialHosts = dialHosts
        self.port = port
    }
}

public struct QuicDialEndpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    /// The default dial endpoint of a tailnet route: its MagicDNS name on the Host relay port.
    public static func vetroRelay(of route: TailnetRoute) -> Self {
        Self(host: route.magicDNSName, port: TailnetRoute.vetroPort)
    }
}

/// The dial endpoint of a tailnet route, or `nil` while the route is not dialable.
public typealias TailnetDialEndpointResolver = @Sendable (TailnetRoute) async -> QuicDialEndpoint?

public extension TailscaleAddressClassifier {
    static func resolveDialTarget(
        for route: TransportRoute,
        port: UInt16,
        resolvedIPs: [String]
    ) -> ResolvedDialTarget? {
        var uniqueIPs: [String] = []
        for rawIP in resolvedIPs {
            let normalized = normalizeIPAddress(rawIP)
            if isIPLiteral(normalized), !uniqueIPs.contains(normalized) {
                uniqueIPs.append(normalized)
            }
        }
        let dialHosts: [String] = switch route {
        case .localNetwork:
            uniqueIPs.filter { !isTailscaleIPAddress($0) }
        case .tailnet:
            uniqueIPs.filter { isTailscaleIPAddress($0) } + uniqueIPs.filter { !isTailscaleIPAddress($0) }
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            []
        }
        guard !dialHosts.isEmpty else {
            return nil
        }
        return ResolvedDialTarget(effectiveRoute: route, dialHosts: dialHosts, port: port)
    }

    static func isIPLiteral(_ host: String) -> Bool {
        let normalized = normalizeIPAddress(host)
        var addr4 = in_addr()
        if inet_pton(AF_INET, normalized, &addr4) == 1 {
            return true
        }
        var addr6 = in6_addr()
        return inet_pton(AF_INET6, normalized, &addr6) == 1
    }

    static func resolveIPAddresses(
        forHost host: String,
        timeoutSeconds: TimeInterval,
        using resolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) async throws(NetworkAdapterError) -> [String] {
        let clampedSeconds = max(0.001, timeoutSeconds)
        return try await resolveIPAddresses(
            forHost: host,
            deadline: ContinuousClock.now + .seconds(clampedSeconds),
            using: resolver
        )
    }

    static func resolveIPAddresses(
        forHost host: String,
        deadline: ContinuousClock.Instant,
        using resolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) async throws(NetworkAdapterError) -> [String] {
        let normalized = normalizeIPAddress(host)
        guard !normalized.isEmpty else {
            return []
        }
        if isIPLiteral(normalized) {
            return [normalized]
        }
        return try await runWithDeadline(deadline) {
            await resolver(normalized)
        }
    }

    static func resolveIPAddresses(forHost host: String) async -> [String] {
        let normalized = normalizeIPAddress(host)
        guard !normalized.isEmpty else {
            return []
        }
        if isIPLiteral(normalized) {
            return [normalized]
        }
        if Task.isCancelled {
            return []
        }
        let box = Mutex<(done: Bool, continuation: CheckedContinuation<[String], Never>?)>((false, nil))
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldDispatch = box.withLock { current -> Bool in
                    guard !current.done else {
                        return false
                    }
                    current.continuation = continuation
                    return true
                }
                guard shouldDispatch else {
                    continuation.resume(returning: [])
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    let resolved = resolveHostAddressesBlocking(normalized)
                    let pending = box.withLock { current -> CheckedContinuation<[String], Never>? in
                        guard !current.done else {
                            return nil
                        }
                        current.done = true
                        let saved = current.continuation
                        current.continuation = nil
                        return saved
                    }
                    pending?.resume(returning: resolved)
                }
            }
        } onCancel: {
            let pending = box.withLock { current -> CheckedContinuation<[String], Never>? in
                guard !current.done else {
                    return nil
                }
                current.done = true
                let saved = current.continuation
                current.continuation = nil
                return saved
            }
            pending?.resume(returning: [])
        }
    }

    private static func resolveHostAddressesBlocking(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var resultPointer: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &resultPointer) == 0, let head = resultPointer else {
            return []
        }
        defer { freeaddrinfo(head) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let current = cursor {
            if let formatted = formatSockaddr(current.pointee.ai_addr) {
                let normalized = normalizeIPAddress(formatted)
                if !addresses.contains(normalized) {
                    addresses.append(normalized)
                }
            }
            cursor = current.pointee.ai_next
        }
        return addresses
    }

    private static func formatSockaddr(_ pointer: UnsafePointer<sockaddr>?) -> String? {
        guard let pointer else {
            return nil
        }
        let family = Int32(pointer.pointee.sa_family)
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if family == AF_INET {
            return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                var addr = sin.pointee.sin_addr
                guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil else {
                    return nil
                }
                let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(bytes: utf8, encoding: .utf8)
            }
        }
        if family == AF_INET6 {
            return pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { sin6 in
                var addr = sin6.pointee.sin6_addr
                guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil else {
                    return nil
                }
                let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(bytes: utf8, encoding: .utf8)
            }
        }
        return nil
    }
}

private final class DeadlineRaceBox<T: Sendable>: Sendable {
    private struct State: Sendable {
        var done = false
        var continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>?
        var operationTask: Task<Void, Never>?
        var timerTask: Task<Void, Never>?
    }

    private struct Handles: Sendable {
        let continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>?
        let operationTask: Task<Void, Never>?
        let timerTask: Task<Void, Never>?
    }

    private let state = Mutex(State())

    func register(_ continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>) -> Bool {
        state.withLock { box in
            guard !box.done else {
                return false
            }
            box.continuation = continuation
            return true
        }
    }

    func attach(operationTask: Task<Void, Never>, timerTask: Task<Void, Never>) {
        let alreadyDone = state.withLock { box -> Bool in
            if box.done {
                return true
            }
            box.operationTask = operationTask
            box.timerTask = timerTask
            return false
        }
        if alreadyDone {
            let queue = DispatchQueue.global(qos: .utility)
            queue.async { operationTask.cancel() }
            queue.async { timerTask.cancel() }
        }
    }

    func finish(_ result: Result<T, NetworkAdapterError>) {
        let handles = state.withLock { box -> Handles in
            guard !box.done else {
                return Handles(continuation: nil, operationTask: nil, timerTask: nil)
            }
            box.done = true
            let captured = Handles(
                continuation: box.continuation,
                operationTask: box.operationTask,
                timerTask: box.timerTask
            )
            box.continuation = nil
            box.operationTask = nil
            box.timerTask = nil
            return captured
        }
        handles.continuation?.resume(returning: result)
        let queue = DispatchQueue.global(qos: .utility)
        if let operationTask = handles.operationTask {
            queue.async { operationTask.cancel() }
        }
        if let timerTask = handles.timerTask {
            queue.async { timerTask.cancel() }
        }
    }
}

func runWithTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws(NetworkAdapterError) -> T {
    let clampedSeconds = max(0.001, seconds)
    return try await runWithDeadline(
        ContinuousClock.now + .seconds(clampedSeconds),
        operation: operation
    )
}

func runWithDeadline<T: Sendable>(
    _ deadline: ContinuousClock.Instant,
    operation: @escaping @Sendable () async throws -> T
) async throws(NetworkAdapterError) -> T {
    if Task.isCancelled {
        throw .connectionClosed
    }
    if ContinuousClock.now >= deadline {
        throw .requestTimedOut
    }
    let race = DeadlineRaceBox<T>()
    let result: Result<T, NetworkAdapterError> = await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            guard race.register(continuation) else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            let opTask = Task {
                do {
                    try await race.finish(.success(operation()))
                } catch let adapterError as NetworkAdapterError {
                    race.finish(.failure(adapterError))
                } catch is CancellationError {
                    race.finish(.failure(.connectionClosed))
                } catch {
                    race.finish(.failure(.connectionFailed(error.localizedDescription)))
                }
            }
            let timerTask = Task {
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                    race.finish(.failure(.requestTimedOut))
                } catch {}
            }
            race.attach(operationTask: opTask, timerTask: timerTask)
        }
    } onCancel: {
        race.finish(.failure(.connectionClosed))
    }
    return try result.get()
}
