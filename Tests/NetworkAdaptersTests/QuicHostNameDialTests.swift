import CryptoNoise
import Darwin
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("QUIC Dials by Host Name", .loopbackNetwork, .timeLimit(.minutes(1)))
struct QuicHostNameDialTests {
    @Test(
        "Two QUIC dials by localhost connect on a former Client port to a Host on one loopback address",
        arguments: LoopbackAddress.allCases
    )
    func twoLocalhostDialsConnectToOneLoopbackAddressOnFormerClientPort(address: LoopbackAddress) async throws {
        try await expectTwoDialsConnectOnFormerClientPort(
            toward: .name("localhost", nil),
            earlierClientDial: address.host,
            hostListeningOnlyOn: address
        )
    }

    @Test(
        "Two QUIC dials by an IP literal host name connect on a former Client port [control:quic-host-name-dial]",
        arguments: [NWEndpoint.Host.name("127.0.0.1", nil), .name("::1", nil)]
    )
    func twoIPLiteralNameDialsConnectOnFormerClientPort(host: NWEndpoint.Host) async throws {
        try await expectTwoDialsConnectOnFormerClientPort(toward: host, earlierClientDial: host)
    }

    @Test("Failed or cancelled former-port release stops the earlier Host listener")
    func failedOrCancelledFormerPortReleaseStopsEarlierHost() async throws {
        let simulatedFailure = NetworkAdapterError.listenerFailed("simulated probe failure")
        let failureHost = HostQuicServer(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        let failureReleaseState = Mutex<(port: UInt16, boundPort: UInt16?)?>(nil)
        await #expect(throws: simulatedFailure) {
            _ = try await acquireFormerClientPort(
                using: failureHost,
                toward: .ipv4(.loopback),
                bindScope: .ipv4,
                releasePort: { _, port, _ in
                    let boundPort = await failureHost.boundPort
                    failureReleaseState.withLock { $0 = (port, boundPort) }
                    throw simulatedFailure
                }
            )
        }
        let observedFailure = try #require(failureReleaseState.withLock { $0 })
        #expect(observedFailure.port > 0)
        #expect(observedFailure.boundPort == observedFailure.port)
        #expect(await failureHost.boundPort == nil)

        let cancelHost = HostQuicServer(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        let cancelReleaseState = Mutex<(port: UInt16, boundPort: UInt16?)?>(nil)
        await #expect(throws: CancellationError.self) {
            _ = try await acquireFormerClientPort(
                using: cancelHost,
                toward: .ipv4(.loopback),
                bindScope: .ipv4,
                releasePort: { _, port, _ in
                    let boundPort = await cancelHost.boundPort
                    cancelReleaseState.withLock { $0 = (port, boundPort) }
                    throw CancellationError()
                }
            )
        }
        let observedCancel = try #require(cancelReleaseState.withLock { $0 })
        #expect(observedCancel.port > 0)
        #expect(observedCancel.boundPort == observedCancel.port)
        #expect(await cancelHost.boundPort == nil)
    }

    @Test("UDP port release probe polls only on EADDRINUSE and reports other socket errors immediately")
    func udpPortReleaseProbeReportsNonInUseErrorsImmediately() async throws {
        let socketAttempts = Mutex(0)
        var socketError: NetworkAdapterError?
        do {
            try await waitUntilUDPPortReleased(41234, bindScope: .ipv4) { _, _ in
                socketAttempts.withLock { $0 += 1 }
                return .failed(operation: "socket", code: EMFILE)
            }
        } catch let error as NetworkAdapterError {
            socketError = error
        }
        #expect(socketAttempts.withLock { $0 } == 1)
        #expect(socketError == .listenerFailed("former Client UDP port 41234 probe socket failed with errno \(EMFILE)"))

        let optAttempts = Mutex(0)
        var optError: NetworkAdapterError?
        do {
            try await waitUntilUDPPortReleased(41234, bindScope: .ipv6) { _, _ in
                optAttempts.withLock { $0 += 1 }
                return .failed(operation: "setsockopt", code: EINVAL)
            }
        } catch let error as NetworkAdapterError {
            optError = error
        }
        #expect(optAttempts.withLock { $0 } == 1)
        #expect(
            optError == .listenerFailed("former Client UDP port 41234 probe setsockopt failed with errno \(EINVAL)")
        )

        let pollAttempts = Mutex(0)
        try await waitUntilUDPPortReleased(41234, bindScope: nil) { _, _ in
            let attempt = pollAttempts.withLock { current -> Int in
                current += 1
                return current
            }
            return attempt == 1 ? .inUse : .available
        }
        #expect(pollAttempts.withLock { $0 } == 2)
    }

    @Test("UDP port release probe throws CancellationError when cancelled before or during an available probe")
    func udpPortReleaseProbeChecksCancellationBeforeAvailableProbe() async {
        let preCancelProbeCalls = Mutex(0)
        let preCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await waitUntilUDPPortReleased(41234, bindScope: .ipv4) { _, _ in
                preCancelProbeCalls.withLock { $0 += 1 }
                return .available
            }
        }
        await #expect(throws: CancellationError.self) {
            try await preCancelled.value
        }
        #expect(preCancelProbeCalls.withLock { $0 } == 0)

        let duringProbeCalls = Mutex(0)
        let cancelledDuringProbe = Task {
            try await waitUntilUDPPortReleased(41234, bindScope: .ipv4) { _, _ in
                duringProbeCalls.withLock { $0 += 1 }
                withUnsafeCurrentTask { $0?.cancel() }
                return .available
            }
        }
        await #expect(throws: CancellationError.self) {
            try await cancelledDuringProbe.value
        }
        #expect(duringProbeCalls.withLock { $0 } == 1)
    }
}

enum LoopbackAddress: String, CaseIterable, Sendable {
    case ipv4 = "127.0.0.1"
    case ipv6 = "::1"

    var host: NWEndpoint.Host {
        switch self {
        case .ipv4:
            .ipv4(.loopback)
        case .ipv6:
            .ipv6(.loopback)
        }
    }
}

private final class DialSources: Sendable {
    private let recorded = Mutex<Set<String?>>([])

    var addresses: Set<String?> {
        recorded.withLock { $0 }
    }

    func record(_ connection: NWConnection) -> String? {
        let address = TailscaleAddressClassifier.extractRemoteIPAddress(from: connection.endpoint)
        recorded.withLock { _ = $0.insert(address) }
        return address
    }
}

private func expectTwoDialsConnectOnFormerClientPort(
    toward host: NWEndpoint.Host,
    earlierClientDial earlierClientHost: NWEndpoint.Host,
    hostListeningOnlyOn loopback: LoopbackAddress? = nil
) async throws {
    let hostKey = NoisePrivateKey()
    let clientKey = NoisePrivateKey()
    let peerStore = InMemoryPeerStore(initialPeers: [
        PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
    ])
    let earlierHost = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
    let formerClientPort = try await acquireFormerClientPort(
        using: earlierHost,
        toward: earlierClientHost,
        bindScope: loopback
    )

    let dialSources = DialSources()
    let server = HostQuicServer(
        arbiter: HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore),
        configuration: HostQuicConfiguration(),
        ingress: .network(remoteAddress: { dialSources.record($0) }, localHost: loopback?.host)
    )
    let port = try await server.listen(port: formerClientPort)
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let session = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await session.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    let activeSessionID = try #require(await server.activeSessionID)

    let probe = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await probe.probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    #expect(await server.activeSessionID == activeSessionID)
    if let loopback {
        #expect(dialSources.addresses == [loopback.rawValue])
    }

    await probe.close()
    await session.close()
    await server.stop()
    await server.arbiter.stopAll()
}

func acquireFormerClientPort(
    using earlierHost: HostQuicServer,
    toward host: NWEndpoint.Host,
    bindScope: LoopbackAddress? = nil,
    releasePort: (NWEndpoint.Host, UInt16, LoopbackAddress?) async throws -> UInt16 = dialAndReleaseLocalPort
) async throws -> UInt16 {
    let earlierPort = try await earlierHost.listen(port: 0)
    let outcome: Result<UInt16, any Error>
    do {
        outcome = try await .success(releasePort(host, earlierPort, bindScope))
    } catch {
        outcome = .failure(error)
    }
    await earlierHost.stop()
    return try outcome.get()
}

func dialAndReleaseLocalPort(
    toward host: NWEndpoint.Host,
    port: UInt16,
    bindScope: LoopbackAddress? = nil
) async throws -> UInt16 {
    let localPort = try await dialAndCancelQUICLocalPort(toward: host, port: port)
    try await waitUntilUDPPortReleased(localPort, bindScope: bindScope)
    return localPort
}

private func dialAndCancelQUICLocalPort(toward host: NWEndpoint.Host, port: UInt16) async throws -> UInt16 {
    let queue = DispatchQueue(label: "test.quic.former-client-port")
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
    let localPort: NWEndpoint.Port
    do {
        try await waitUntilConnectionReady(connection, queue: queue)
        guard case let .hostPort(_, boundPort) = try #require(connection.currentPath?.localEndpoint) else {
            throw NetworkAdapterError.connectionFailed("the Client flow has no local port")
        }
        localPort = boundPort
    } catch {
        connection.forceCancel()
        throw error
    }
    await withCheckedContinuation { (cancelled: CheckedContinuation<Void, Never>) in
        connection.stateUpdateHandler = { state in
            if case .cancelled = state {
                connection.stateUpdateHandler = nil
                cancelled.resume()
            }
        }
        connection.forceCancel()
    }
    return localPort.rawValue
}

private enum UDPPortProbeOutcome: Equatable, Sendable {
    case available
    case inUse
    case failed(operation: String, code: Int32)
}

private func waitUntilUDPPortReleased(
    _ port: UInt16,
    bindScope: LoopbackAddress?,
    probe: (UInt16, LoopbackAddress?) -> UDPPortProbeOutcome = probeLocalUDPPort
) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        try Task.checkCancellation()
        switch probe(port, bindScope) {
        case .available:
            try Task.checkCancellation()
            return
        case .inUse:
            guard ContinuousClock.now < deadline else {
                throw NetworkAdapterError.listenerFailed("former Client UDP port \(port) stayed bound after cancel")
            }
            try await Task.sleep(for: .milliseconds(1))
        case let .failed(operation, code):
            throw NetworkAdapterError.listenerFailed(
                "former Client UDP port \(port) probe \(operation) failed with errno \(code)"
            )
        }
    }
}

private func probeLocalUDPPort(_ port: UInt16, bindScope: LoopbackAddress?) -> UDPPortProbeOutcome {
    switch bindScope {
    case .ipv4:
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            return .failed(operation: "socket", code: errno)
        }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return bindProbeSocket(fd, address: &addr)
    case .ipv6, nil:
        let fd = socket(AF_INET6, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            return .failed(operation: "socket", code: errno)
        }
        defer { close(fd) }
        var v6Only: Int32 = bindScope == .ipv6 ? 1 : 0
        guard setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6Only, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            return .failed(operation: "setsockopt", code: errno)
        }
        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = port.bigEndian
        addr.sin6_addr = bindScope == .ipv6 ? in6addr_loopback : in6addr_any
        return bindProbeSocket(fd, address: &addr)
    }
}

private func bindProbeSocket<Address>(_ fd: Int32, address: inout Address) -> UDPPortProbeOutcome {
    let bindError: Int32? = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddr in
            bind(fd, sockAddr, socklen_t(MemoryLayout<Address>.size)) == 0 ? nil : errno
        }
    }
    guard let bindError else {
        return .available
    }
    return bindError == EADDRINUSE ? .inUse : .failed(operation: "bind", code: bindError)
}
