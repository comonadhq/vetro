import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private final class TrackedFakeSocket: SocketLifetime, Sendable {
    let isAborted = Mutex(false)
    let isClosed = Mutex(false)
    private let releaseContinuation = Mutex<CheckedContinuation<Void, Never>?>(nil)

    func abort() {
        isAborted.withLock { $0 = true }
        let pending = releaseContinuation.withLock { current -> CheckedContinuation<Void, Never>? in
            let next = current
            current = nil
            return next
        }
        pending?.resume()
    }

    func waitUntilAborted() async {
        if isAborted.withLock({ $0 }) {
            return
        }
        await withCheckedContinuation { continuation in
            let shouldResumeNow = releaseContinuation.withLock { current -> Bool in
                if isAborted.withLock({ $0 }) {
                    return true
                }
                current = continuation
                return false
            }
            if shouldResumeNow {
                continuation.resume()
            }
        }
    }

    func waitForClosure() async {
        isClosed.withLock { $0 = true }
    }
}

@Suite("OrderedRouteProbe, SocketOperation, and QUIC Deadline Safety")
struct OrderedRouteProbeTests {
    private let studioTailnet: TailnetRoute

    init() throws {
        studioTailnet = try TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")
    }

    @Test("withSocketDeadline aborts socket synchronously on timeout and awaits closure")
    func socketDeadlineAbortsAndClosesOnTimeout() async {
        let socket = TrackedFakeSocket()
        let deadline = ContinuousClock.now + .milliseconds(40)

        do {
            _ = try await withSocketDeadline(deadline, lifetime: socket) {
                await socket.waitUntilAborted()
                throw NetworkAdapterError.connectionClosed
            }
            Issue.record("Expected timeout error")
        } catch {
            #expect(error == .requestTimedOut)
        }
        #expect(socket.isAborted.withLock { $0 } == true)
        #expect(socket.isClosed.withLock { $0 } == true)
    }

    @Test("Higher-priority probe winning cancels and joins lower-priority probes with zero open handles")
    func higherPriorityWinnerCancelsAndJoinsLosers() async throws {
        let routes: [TransportRoute] = [
            .localNetwork(host: "192.168.1.20", port: 7443),
            .tailnet(studioTailnet),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]
        var planner = try FailoverPlanner(routes: routes)
        let cycle = try planner.nextCycle()
        let now = ContinuousClock.now
        let schedule = ScheduledRouteProbe.schedule(
            for: cycle,
            now: now,
            staggerOverride: .milliseconds(10),
            perRouteTimeout: .seconds(2)
        )

        let activeSockets = Mutex<Int>(0)
        let tailscaleStarted = Mutex(false)
        let lanRelease = TrackedFakeSocket()
        let tsSocket = TrackedFakeSocket()

        let outcome = await OrderedRouteProbe.preferred(schedule) { _, scheduled throws(NetworkAdapterError) in
            activeSockets.withLock { $0 += 1 }
            defer { activeSockets.withLock { $0 -= 1 } }
            switch scheduled.route {
            case .localNetwork:
                try? await Task.sleep(for: .milliseconds(35))
                return "lan-winner"
            case .tailnet:
                tailscaleStarted.withLock { $0 = true }
                return try await withSocketDeadline(scheduled.deadline, lifetime: tsSocket) {
                    await tsSocket.waitUntilAborted()
                    throw NetworkAdapterError.connectionClosed
                }
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                try? await Task.sleep(for: .seconds(2))
                throw .requestTimedOut
            }
        }
        lanRelease.abort()

        guard case let .selected(index, value, remaining) = outcome else {
            Issue.record("Expected LAN winner, got \(outcome)")
            return
        }
        #expect(index == 0)
        #expect(value == "lan-winner")
        #expect(remaining == [1, 2])
        #expect(activeSockets.withLock { $0 } == 0)
        if tailscaleStarted.withLock({ $0 }) {
            #expect(tsSocket.isClosed.withLock { $0 } == true)
        }
    }

    @Test("Lower-priority success waits for higher-priority probe and wins immediately when higher fails")
    func lowerPriorityWaitsThenWinsWhenHigherFails() async throws {
        let routes: [TransportRoute] = [
            .localNetwork(host: "192.168.1.20", port: 7443),
            .tailnet(studioTailnet),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]
        var planner = try FailoverPlanner(routes: routes)
        let cycle = try planner.nextCycle()
        let schedule = ScheduledRouteProbe.schedule(
            for: cycle,
            now: .now,
            staggerOverride: .milliseconds(5),
            perRouteTimeout: .seconds(2)
        )

        let outcome = await OrderedRouteProbe.preferred(schedule) { _, scheduled throws(NetworkAdapterError) in
            switch scheduled.route {
            case .localNetwork:
                try? await Task.sleep(for: .milliseconds(50))
                throw .connectionFailed("lan unreachable")
            case .tailnet:
                "ts-winner"
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                try? await Task.sleep(for: .seconds(2))
                throw .requestTimedOut
            }
        }

        guard case let .selected(index, value, remaining) = outcome else {
            Issue.record("Expected Tailscale winner, got \(outcome)")
            return
        }
        #expect(index == 1)
        #expect(value == "ts-winner")
        #expect(remaining == [2])
    }

    @Test("Lower-ranked Cloudflare Access failure does not abort pending higher-priority route")
    func lowerRankedAccessErrorDoesNotAbortHigherRoute() async throws {
        let routes: [TransportRoute] = [
            .localNetwork(host: "192.168.1.20", port: 7443),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]
        var planner = try FailoverPlanner(routes: routes)
        let cycle = try planner.nextCycle()
        let schedule = ScheduledRouteProbe.schedule(
            for: cycle,
            now: .now,
            staggerOverride: .milliseconds(5),
            perRouteTimeout: .seconds(2)
        )

        let outcome = await OrderedRouteProbe.preferred(schedule) { _, scheduled throws(NetworkAdapterError) in
            switch scheduled.route {
            case .localNetwork:
                try? await Task.sleep(for: .milliseconds(45))
                return "lan-winner"
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                throw .cloudflareAccessUnauthorized("401")
            case .tailnet:
                throw .connectionFailed("unused")
            }
        }

        guard case let .selected(index, value, _) = outcome else {
            Issue.record("Expected LAN to win despite Cloudflare 401, got \(outcome)")
            return
        }
        #expect(index == 0)
        #expect(value == "lan-winner")
    }

    @Test("Host-wide terminal rejection stops failover across routes")
    func hostWideTerminalRejectionStopsRecovery() async throws {
        let routes: [TransportRoute] = [
            .localNetwork(host: "192.168.1.20", port: 7443),
            .tailnet(studioTailnet)
        ]
        var planner = try FailoverPlanner(routes: routes)
        let cycle = try planner.nextCycle()
        let schedule = ScheduledRouteProbe.schedule(
            for: cycle,
            now: .now,
            staggerOverride: .milliseconds(5),
            perRouteTimeout: .seconds(2)
        )

        let outcome = await OrderedRouteProbe.preferred(schedule) { _, scheduled throws(NetworkAdapterError) in
            switch scheduled.route {
            case .localNetwork:
                throw .unauthorizedPeer
            case .tailnet, .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                try? await Task.sleep(for: .seconds(1))
                return "should-not-win"
            }
        }

        guard case let .terminal(error) = outcome else {
            Issue.record("Expected terminal unauthorizedPeer, got \(outcome)")
            return
        }
        #expect(error == .unauthorizedPeer)
    }

    @Test("ClientQuicTransport bounds stalled handshake with overall connect timeout", .loopbackNetwork)
    func clientQuicConnectBoundsStalledHandshake() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let listener = try makeHostNWListener(port: 0)
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.stalled-quic")
        let accepted = Mutex<[NWConnection]>([])
        listener.newConnectionHandler = { connection in
            accepted.withLock { $0.append(connection) }
            connection.start(queue: queue)
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        defer {
            listener.cancel()
            for conn in accepted.withLock({ $0 }) {
                conn.cancel()
            }
        }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        do {
            _ = try await client.connect(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 0.15
            )
            Issue.record("Expected requestTimedOut on stalled QUIC handshake")
        } catch {
            #expect(error == .requestTimedOut)
        }
        let connected = await client.isConnected
        #expect(connected == false)
    }

    @Test("withSocketDeadline maps URLError timedOut to requestTimedOut")
    func withSocketDeadlineMapsURLErrorTimedOutToRequestTimedOut() async {
        let lifetime = CompositeSocketLifetime()
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await withSocketDeadline(
                deadlineFromNow(seconds: 2.0),
                lifetime: lifetime
            ) { () async throws -> Int in
                throw URLError(.timedOut)
            }
        }
    }
}
