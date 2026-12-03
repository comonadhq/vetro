#if os(macOS)
    import CoreProtocol
    import CryptoNoise
    import Foundation
    import Network
    import Synchronization
    import Testing
    import TransportCore
    @testable import NetworkAdapters

    private actor BaseV1QuicHostStub {
        private let hostKey: NoisePrivateKey
        private let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.v1host")
        private var listener: NWListener?

        init(hostKey: NoisePrivateKey) {
            self.hostKey = hostKey
        }

        func start() async throws -> UInt16 {
            let params = try makeHostQuicParameters()
            let listener = try NWListener(using: params, on: .any)
            self.listener = listener
            return try await withCheckedThrowingContinuation { continuation in
                let resumed = Mutex(false)
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let shouldResume = resumed.withLock { flag -> Bool in
                            guard !flag else { return false }
                            flag = true
                            return true
                        }
                        if shouldResume {
                            continuation.resume(returning: listener.port?.rawValue ?? 0)
                        }
                    case let .failed(error):
                        let shouldResume = resumed.withLock { flag -> Bool in
                            guard !flag else { return false }
                            flag = true
                            return true
                        }
                        if shouldResume {
                            continuation.resume(throwing: error)
                        }
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { await self?.handleConnection(connection) }
                }
                listener.start(queue: queue)
            }
        }

        func stop() {
            listener?.cancel()
            listener = nil
        }

        private func handleConnection(_ connection: NWConnection) async {
            let targetQueue = queue
            do {
                try await waitUntilConnectionReady(connection, queue: targetQueue)
                let channel = QuicStreamChannel(connection: connection)
                defer { Task { await channel.close() } }
                let modeByte = try await channel.readExact(count: 1)[0]
                let lenBytes = try await channel.readExact(count: 2)
                let msg1Len = decodeBigEndianUInt16(lenBytes)
                let msg1 = try await channel.readExact(count: msg1Len)
                var responder = try HandshakeState(
                    pattern: .ik,
                    role: .responder,
                    localStatic: hostKey,
                    prologue: HostQuicConfiguration.protocolPrologue
                )
                _ = try responder.readMessage(msg1)
                let msg2 = try responder.writeMessage(payload: Data())
                var transport = try responder.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
                let accepted = try HandshakeServerResponse.accepted(noiseMessage2: msg2).encode()
                try await channel.sendRaw(accepted)

                let confirmCiphertext = try await channel.readLengthPrefixedCiphertext()
                let confirmPlain = try transport.decrypt(confirmCiphertext)
                guard confirmPlain == Data("vetro-confirm-v1".utf8) else { return }
                let v1ReadyAck = try transport.encrypt(Data("vetro-ready-v1".utf8))
                let readyWire = try HandshakeFinalResponse.ready(encryptedAck: v1ReadyAck).encode()
                try await channel.sendRaw(readyWire)

                guard modeByte == HandshakeWireMode.reconnect.rawValue else { return }
                let nextCiphertext = try await channel.readLengthPrefixedCiphertext()
                _ = try transport.decrypt(nextCiphertext)
            } catch {
                connection.cancel()
            }
        }
    }

    @Suite("Protocol v1 Handshake Version Detection and Terminal Failover")
    struct ProtocolV1HandshakeDetectionTests {
        @Test("v2 Client detects base v1 Host during handshake before hello and stops failover")
        func v2ClientDetectsBaseV1HostHandshakeAndFailsTerminal() async throws {
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let v1Host = BaseV1QuicHostStub(hostKey: hostKey)
            let port = try await v1Host.start()
            defer { Task { await v1Host.stop() } }

            let probeClient = ClientQuicTransport(clientStaticKey: clientKey)
            await #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(1))) {
                _ = try await probeClient.probe(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostKey.publicKey,
                    timeoutSeconds: 2.0
                )
            }
            await probeClient.close()

            let connectClient = ClientQuicTransport(clientStaticKey: clientKey)
            await #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(1))) {
                _ = try await connectClient.connect(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostKey.publicKey
                )
            }
            await connectClient.close()

            #expect(OrderedRouteProbe.defaultHostWideTerminal(.protocolViolation(.unsupportedProtocolVersion(1))))

            let schedule = [
                ScheduledRouteProbe(
                    route: .localNetwork(host: "127.0.0.1", port: port),
                    startAt: .now,
                    deadline: .now + .seconds(2)
                ),
                ScheduledRouteProbe(
                    route: .tailscaleDirect(host: "100.64.0.9", port: port),
                    startAt: .now + .milliseconds(250),
                    deadline: .now + .seconds(2)
                )
            ]
            let outcome = await OrderedRouteProbe.preferred(schedule) { item throws(NetworkAdapterError) -> Int in
                let host: String
                let targetPort: UInt16
                switch item.route {
                case let .localNetwork(h, p), let .tailscaleDirect(h, p):
                    host = h
                    targetPort = p
                case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                    throw .connectionClosed
                }
                let client = ClientQuicTransport(clientStaticKey: clientKey)
                defer { Task { await client.close() } }
                return try await client.probe(
                    host: host,
                    port: targetPort,
                    hostPublicKey: hostKey.publicKey,
                    timeoutSeconds: 2.0
                ).latencyMs
            }
            if case .terminal(.protocolViolation(.unsupportedProtocolVersion(1))) = outcome {
                return
            }
            Issue.record("Expected terminal unsupportedProtocolVersion(1), got \(outcome)")
        }
    }
#endif
