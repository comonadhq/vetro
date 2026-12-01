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

public extension TailscaleAddressClassifier {
    static func isTailscaleHost(_ host: String) -> Bool {
        let normalized = normalizeIPAddress(host).lowercased()
        if isTailscaleIPAddress(normalized) {
            return true
        }
        let trimmedDot = normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized
        return trimmedDot.hasSuffix(".ts.net")
    }

    static func classifyRoute(_ route: TransportRoute, resolvedIPs: [String]) -> TransportRoute {
        guard case let .localNetwork(host, port) = route else {
            return route
        }
        let normalized = normalizeIPAddress(host)
        if isTailscaleHost(normalized) || resolvedIPs.contains(where: { isTailscaleIPAddress($0) }) {
            return .tailscaleDirect(host: normalized, port: port)
        }
        return route
    }

    static func resolveDialTarget(
        for route: TransportRoute,
        resolvedIPs: [String]
    ) -> ResolvedDialTarget? {
        var uniqueIPs: [String] = []
        for rawIP in resolvedIPs {
            let normalized = normalizeIPAddress(rawIP)
            if isIPLiteral(normalized), !uniqueIPs.contains(normalized) {
                uniqueIPs.append(normalized)
            }
        }
        switch route {
        case let .localNetwork(host, port):
            let effectiveRoute = classifyRoute(route, resolvedIPs: uniqueIPs)
            let normalized = normalizeIPAddress(host)
            if isIPLiteral(normalized) {
                return ResolvedDialTarget(effectiveRoute: effectiveRoute, dialHosts: [normalized], port: port)
            }
            if case .tailscaleDirect = effectiveRoute {
                let ordered = uniqueIPs.filter { isTailscaleIPAddress($0) }
                    + uniqueIPs.filter { !isTailscaleIPAddress($0) }
                guard !ordered.isEmpty else {
                    return nil
                }
                return ResolvedDialTarget(effectiveRoute: effectiveRoute, dialHosts: ordered, port: port)
            }
            let eligible = uniqueIPs.filter { !isTailscaleIPAddress($0) }
            guard !eligible.isEmpty else {
                return nil
            }
            return ResolvedDialTarget(effectiveRoute: effectiveRoute, dialHosts: eligible, port: port)
        case let .tailscaleDirect(host, port):
            let normalized = normalizeIPAddress(host)
            if isIPLiteral(normalized) {
                return ResolvedDialTarget(effectiveRoute: route, dialHosts: [normalized], port: port)
            }
            let ordered = uniqueIPs.filter { isTailscaleIPAddress($0) }
                + uniqueIPs.filter { !isTailscaleIPAddress($0) }
            guard !ordered.isEmpty else {
                return nil
            }
            return ResolvedDialTarget(effectiveRoute: route, dialHosts: ordered, port: port)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return nil
        }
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
