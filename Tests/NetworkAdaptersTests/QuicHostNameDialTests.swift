import CryptoNoise
import dnssd
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("QUIC Dials by Host Name", .timeLimit(.minutes(1)))
struct QuicHostNameDialTests {
    @Test(
        "Two QUIC dials by a resolved host name connect on a former Client port",
        arguments: [LoopbackAddressRecord.ipv4Only, .ipv6Only]
    )
    func twoResolvedHostNameDialsConnectOnFormerClientPort(record: LoopbackAddressRecord) async throws {
        let hostName = try await LocalOnlyHostName(resolvingTo: record)
        defer { hostName.unregister() }
        try await expectTwoDialsConnectOnFormerClientPort(toward: hostName.host, earlierClientDial: record.literal)
    }

    @Test(
        "Two QUIC dials by an IP literal host name connect on a former Client port [control:quic-host-name-dial]",
        arguments: [NWEndpoint.Host.name("127.0.0.1", nil), .name("::1", nil)]
    )
    func twoIPLiteralNameDialsConnectOnFormerClientPort(host: NWEndpoint.Host) async throws {
        try await expectTwoDialsConnectOnFormerClientPort(toward: host, earlierClientDial: host)
    }
}

enum LoopbackAddressRecord: Sendable {
    case ipv4Only
    case ipv6Only

    var recordType: UInt16 {
        switch self {
        case .ipv4Only:
            UInt16(kDNSServiceType_A)
        case .ipv6Only:
            UInt16(kDNSServiceType_AAAA)
        }
    }

    var literal: NWEndpoint.Host {
        switch self {
        case .ipv4Only:
            .ipv4(.loopback)
        case .ipv6Only:
            .ipv6(.loopback)
        }
    }

    var address: [UInt8] {
        switch self {
        case .ipv4Only:
            [127, 0, 0, 1]
        case .ipv6Only:
            [UInt8](repeating: 0, count: 15) + [1]
        }
    }
}

private final class LocalOnlyHostName {
    let host: NWEndpoint.Host
    private let connection: DNSServiceRef
    private let callbackQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.local-only-name")
    private let reply = RegistrationReply()

    init(resolvingTo record: LoopbackAddressRecord) async throws {
        var created: DNSServiceRef?
        guard Int(DNSServiceCreateConnection(&created)) == kDNSServiceErr_NoError, let created else {
            throw NetworkAdapterError.connectionFailed("mDNSResponder refused a connection")
        }
        let name = "vetro-quic-\(UUID().uuidString.lowercased()).local"
        connection = created
        host = .name(name, nil)
        var isRegistered = false
        defer {
            if !isRegistered {
                unregister()
            }
        }
        guard Int(DNSServiceSetDispatchQueue(created, callbackQueue)) == kDNSServiceErr_NoError else {
            throw NetworkAdapterError.connectionFailed("mDNSResponder refused the callback queue of \(name)")
        }
        let status = try await reply.wait { context in
            var recordRef: DNSRecordRef?
            return record.address.withUnsafeBytes { address in
                DNSServiceRegisterRecord(
                    created,
                    &recordRef,
                    kDNSServiceFlagsUnique,
                    kDNSServiceInterfaceIndexLocalOnly,
                    "\(name).",
                    record.recordType,
                    UInt16(kDNSServiceClass_IN),
                    UInt16(address.count),
                    address.baseAddress,
                    60,
                    { _, _, _, status, context in
                        guard let context else {
                            return
                        }
                        Unmanaged<RegistrationReply>.fromOpaque(context).takeUnretainedValue().resume(with: status)
                    },
                    context
                )
            }
        }
        guard Int(status) == kDNSServiceErr_NoError else {
            throw NetworkAdapterError.connectionFailed("mDNSResponder refused the record of \(name): \(status)")
        }
        isRegistered = true
    }

    func unregister() {
        callbackQueue.sync { DNSServiceRefDeallocate(connection) }
    }
}

private final class RegistrationReply: Sendable {
    private let waiter = Mutex<CheckedContinuation<DNSServiceErrorType, any Error>?>(nil)

    func wait(
        registering register: (UnsafeMutableRawPointer) -> DNSServiceErrorType
    ) async throws -> DNSServiceErrorType {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiter.withLock { $0 = continuation }
                if Task.isCancelled {
                    cancel()
                    return
                }
                let status = register(Unmanaged.passUnretained(self).toOpaque())
                if Int(status) != kDNSServiceErr_NoError {
                    resume(with: status)
                }
            }
        } onCancel: {
            cancel()
        }
    }

    func resume(with status: DNSServiceErrorType) {
        takeWaiter()?.resume(returning: status)
    }

    private func cancel() {
        takeWaiter()?.resume(throwing: CancellationError())
    }

    private func takeWaiter() -> CheckedContinuation<DNSServiceErrorType, any Error>? {
        waiter.withLock { waiter in
            defer { waiter = nil }
            return waiter
        }
    }
}

private func expectTwoDialsConnectOnFormerClientPort(
    toward host: NWEndpoint.Host,
    earlierClientDial earlierClientHost: NWEndpoint.Host
) async throws {
    let hostKey = NoisePrivateKey()
    let clientKey = NoisePrivateKey()
    let peerStore = InMemoryPeerStore(initialPeers: [
        PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
    ])
    let earlierHost = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
    let earlierPort = try await earlierHost.listen(port: 0)
    let formerClientPort = try await dialAndReleaseLocalPort(toward: earlierClientHost, port: earlierPort)
    await earlierHost.stop()

    let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
    let port = try await server.listen(port: formerClientPort)
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let session = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await session.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    let activeSessionID = try #require(await server.activeSessionID)

    let probe = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await probe.probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    #expect(await server.activeSessionID == activeSessionID)

    await probe.close()
    await session.close()
    await server.stop()
}

func dialAndReleaseLocalPort(toward host: NWEndpoint.Host, port: UInt16) async throws -> UInt16 {
    let queue = DispatchQueue(label: "test.quic.former-client-port")
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
    try await waitUntilConnectionReady(connection, queue: queue)
    guard case let .hostPort(_, localPort) = try #require(connection.currentPath?.localEndpoint) else {
        throw NetworkAdapterError.connectionFailed("the Client flow has no local port")
    }
    await withCheckedContinuation { (cancelled: CheckedContinuation<Void, Never>) in
        connection.stateUpdateHandler = { state in
            if case .cancelled = state {
                cancelled.resume()
            }
        }
        connection.forceCancel()
    }
    return localPort.rawValue
}
