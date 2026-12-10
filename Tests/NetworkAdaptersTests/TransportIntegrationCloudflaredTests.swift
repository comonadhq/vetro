import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Shared Arbiter, Diagnostics, and Cloudflared", .timeLimit(.minutes(1)))
struct TransportIntegrationCloudflaredTests {
    @Test("Shared HostSessionArbiter enforces busy, preemption, revocation [control:cf-shared-arbiter]")
    func sharedArbiterEnforcesContentionPreemptionAndRevocationAcrossTransports() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let clientAKey = NoisePrivateKey()
        let clientBKey = NoisePrivateKey()
        try await peerStore.savePeer(PairedPeer(
            id: "a",
            name: "A",
            publicKey: clientAKey.publicKey,
            pairedAtUnixSeconds: 10
        ))
        try await peerStore.savePeer(PairedPeer(
            id: "b",
            name: "B",
            publicKey: clientBKey.publicKey,
            pairedAtUnixSeconds: 10
        ))

        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let quicServer = HostQuicServer(arbiter: arbiter)
        let dualWSSServer = HostDualWebSocketServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        let dualWSSPort = try await dualWSSServer.listen(port: 0)
        defer {
            Task {
                await quicServer.stop()
                await dualWSSServer.stop()
            }
        }

        let clientAQuic = ClientQuicTransport(clientStaticKey: clientAKey)
        let clientBDualWSS = ClientDualWebSocketTransport(clientStaticKey: clientBKey)
        let clientADualWSS = ClientDualWebSocketTransport(clientStaticKey: clientAKey)
        defer {
            Task {
                await clientAQuic.close()
                await clientBDualWSS.close()
                await clientADualWSS.close()
            }
        }

        _ = try await clientAQuic.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        try await waitForActiveTransportKind(.localNetwork, on: arbiter)

        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: dualWSSPort)
        do {
            _ = try await clientBDualWSS.connect(endpoint: wssEndpoint, hostPublicKey: hostKey.publicKey)
            Issue.record("Expected distinct peer over Dual-WSS to fail with hostBusy")
        } catch {
            #expect(error == .hostBusy)
        }

        _ = try await clientADualWSS.connect(endpoint: wssEndpoint, hostPublicKey: hostKey.publicKey)
        try await waitForActiveTransportKind(.cloudflareNamedTunnel, on: arbiter)
        #expect(await arbiter.activePeerPublicKey == clientAKey.publicKey)

        try await arbiter.revokePeer(publicKey: clientAKey.publicKey)
        #expect(await arbiter.activeSessionID == nil)
        do {
            _ = try await clientADualWSS.connect(endpoint: wssEndpoint, hostPublicKey: hostKey.publicKey)
            Issue.record("Expected revoked peer to be rejected on Dual-WSS")
        } catch {
            #expect(error == .unauthorizedPeer)
        }
    }

    private func waitForActiveTransportKind(_ kind: PeerTransportKind, on arbiter: HostSessionArbiter) async throws {
        while await arbiter.activeTransportKind != kind {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("ConnectionCheckEngine checks Dual-WSS lanes and auth failures [control:cf-connection-check]")
    func connectionCheckDiagnosesCloudflareDualWSSLanesAndAuth() async throws {
        let fixture = try makeIntegrationES256Fixture(kid: "diag-key")
        let validator = try makeIntegrationAccessValidator(fixture: fixture)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)

        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let authBox = Mutex<CloudflareTunnelAuth>(.none)
        let engine = ConnectionCheckEngine(
            cloudflareAuthProvider: { _ in authBox.withLock { $0 } },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in 1 },
            probeDualWSS: { _, auth, key, timeout throws(NetworkAdapterError) in
                let endpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: auth)
                let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
                return try await client.probe(endpoint: endpoint, hostPublicKey: key, timeoutSeconds: timeout).latencyMs
            }
        )
        let route = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")

        let freeResult = await engine.diagnoseRoute(
            route,
            hostPublicKey: hostKey.publicKey,
            hostAllowance: .free(.included)
        )
        #expect(freeResult.status == ConnectionCheckEngine.tierRestrictedStatus(for: .cloudflareTunnel))

        let missingAuth = await engine.diagnoseRoute(route, hostPublicKey: hostKey.publicKey, hostAllowance: .personal)
        if case .authFailed = missingAuth.status {} else {
            Issue.record("Expected authFailed when Cloudflare Access JWT is missing, got \(missingAuth.status)")
        }

        let validJWT = try fixture.signOwnerJWT(email: "owner@comonad.co.uk")
        authBox.withLock { $0 = .accessJWT(validJWT) }
        let okResult = await engine.diagnoseRoute(route, hostPublicKey: hostKey.publicKey, hostAllowance: .personal)
        if case .reachable = okResult.status {} else {
            Issue.record("Expected reachable when Cloudflare Access JWT is valid, got \(okResult.status)")
        }
    }

    #if os(macOS)
        @Test("CloudflaredSupervisor verifies SHA-256, keeps token in env, parses Quick URL")
        func cloudflaredSupervisorChecksumEnvAndQuickTunnel() async throws {
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("vetro-cfd-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempRoot) }
            let archiveBytes = try makeMockCloudflaredTarball(in: tempRoot)
            let goodDigest = DefaultCloudflaredBinaryProvider.sha256Hex(archiveBytes)

            let badProvider = try makeTestBinaryProvider(
                sha256Hex: String(repeating: "0", count: 64),
                cacheDir: tempRoot.appendingPathComponent("bad-cache", isDirectory: true),
                archiveBytes: archiveBytes
            )
            do {
                _ = try await badProvider.resolveBinaryURL()
                Issue.record("Expected SHA-256 mismatch to reject downloaded cloudflared archive")
            } catch {
                if case .cloudflaredUnavailable = error {} else {
                    Issue.record("Unexpected error: \(error)")
                }
            }

            let goodProvider = try makeTestBinaryProvider(
                sha256Hex: goodDigest,
                cacheDir: tempRoot.appendingPathComponent("good-cache", isDirectory: true),
                archiveBytes: archiveBytes
            )
            let runner = RecordingCloudflaredRunner(stderrLines: [
                "2026-12-02T11:00:00Z INF +------------------------------------------------------------+",
                "2026-12-02T11:00:00Z INF |  https://amber-fox-42.trycloudflare.com                    |"
            ])
            let supervisor = CloudflaredSupervisor(
                binaryProvider: goodProvider,
                processRunner: runner,
                clock: { 1_800_000_000 }
            )

            let namedRoute = try await supervisor.startNamedTunnel(
                hostname: "mac.example.com",
                tunnelToken: "secret-tunnel-token"
            )
            #expect(namedRoute == .cloudflareNamedTunnel(hostname: "mac.example.com"))
            let namedLaunch = try #require(runner.recordedLaunches.last)
            #expect(namedLaunch.environment["TUNNEL_TOKEN"] == "secret-tunnel-token")
            #expect(!namedLaunch.arguments.contains("secret-tunnel-token"))

            let disabledGuard = QuickTunnelGuard(isEnabled: false, requiresHostApproval: true, maxIdleSeconds: 300)
            do {
                _ = try await supervisor.startQuickTunnel(localPort: 41779, policyGuard: disabledGuard)
                Issue.record("Expected disabled QuickTunnelGuard to block startQuickTunnel")
            } catch {
                #expect(error == .quickTunnelDisabled)
            }

            let enabledGuard = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 300)
            let quickRoute = try await supervisor.startQuickTunnel(localPort: 41779, policyGuard: enabledGuard)
            #expect(quickRoute == .cloudflareQuickTunnel(hostname: "amber-fox-42.trycloudflare.com"))
            await supervisor.stop()
            #expect(await supervisor.state == .stopped)
        }
    #endif

    @Test("Revocation or same-key QUIC reconnect during media registration never overwrites or drops newer session")
    func revocationDuringMediaRegistrationRejectsStaleInstall() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let quic = HostQuicServer(arbiter: arbiter)
        let dualWSS = HostDualWebSocketServer(arbiter: arbiter)
        let gate = AsyncPauseGate()
        await dualWSS.setMediaRegistrationHook {
            await gate.pauseOnce()
        }
        let quicPort = try await quic.listen(port: 0)
        let wssPort = try await dualWSS.listen(port: 0)
        defer {
            Task {
                await gate.release()
                await quic.stop()
                await dualWSS.stop()
            }
        }

        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await wssClient.close()
                await quicClient.close()
            }
        }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        let wssTask = Task {
            try await wssClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        }
        await gate.waitUntilPaused()

        _ = try await quicClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        let quicSessionID = try #require(await arbiter.activeSessionID)
        await arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            throw .connectionClosed
        }
        await gate.release()

        await #expect(throws: NetworkAdapterError.self) {
            _ = try await wssTask.value
        }
        #expect(await arbiter.activeSessionID == quicSessionID)
        #expect(await arbiter.activeTransportKind == .localNetwork)
        #expect(await dualWSS.pendingMediaBinds.isEmpty)
        #expect(await dualWSS.activeMediaChannels.isEmpty)
    }

    @Test("Failed Dual-WSS media bind never preempts active QUIC session or emits connected")
    func failedDualWSSMediaBindPreservesActiveQUICSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let connectedTransports = Mutex<[PeerTransportKind]>([])
        await arbiter.setSessionEventHandler { event in
            if case let .connected(session) = event {
                connectedTransports.withLock { $0.append(session.transportKind) }
            }
        }
        await installPingEcho(on: arbiter)
        let quic = HostQuicServer(arbiter: arbiter)
        let dualWSS = HostDualWebSocketServer(arbiter: arbiter, mediaBindTimeoutSeconds: 0.25)
        let quicPort = try await quic.listen(port: 0)
        let wssPort = try await dualWSS.listen(port: 0)
        defer {
            Task {
                await quic.stop()
                await dualWSS.stop()
            }
        }

        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        defer { Task { await quicClient.close() } }
        _ = try await quicClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        let quicSessionID = try #require(await arbiter.activeSessionID)

        try await runControlOnlyReconnectWithoutMediaBind(
            port: wssPort,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey
        )
        try await Task.sleep(for: .milliseconds(350))

        #expect(await arbiter.activeSessionID == quicSessionID)
        #expect(await arbiter.activeTransportKind == .localNetwork)
        #expect(connectedTransports.withLock { $0 } == [.localNetwork])
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 42).encode())
        try await quicClient.sendFrame(ping)
        let pong = try await quicClient.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 42))
    }
}

private func runControlOnlyReconnectWithoutMediaBind(
    port: UInt16,
    clientKey: NoisePrivateKey,
    hostPublicKey: NoisePublicKey
) async throws {
    let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/control"))
    let session = URLSession(configuration: loopbackTestSessionConfig())
    defer { session.invalidateAndCancel() }
    let ws = session.webSocketTask(with: url)
    ws.resume()
    var handshake = try HandshakeState(
        pattern: .ik,
        role: .initiator,
        localStatic: clientKey,
        remoteStatic: hostPublicKey,
        prologue: HostQuicConfiguration.protocolPrologue
    )
    let msg1 = try handshake.writeMessage(payload: Data())
    let wire = try HandshakeClientMessage.reconnect(noiseMessage1: msg1).encode()
    try await ws.send(.data(wire))
    guard case let .data(respBytes) = try await ws.receive(),
          case let .accepted(msg2) = try HandshakeServerResponse.decode(respBytes)
    else {
        Issue.record("Expected accepted Noise message2 on control lane")
        return
    }
    _ = try handshake.readMessage(msg2)
    var transport = try handshake.finalize()
    try await ws.send(.data(transport.encrypt(HandshakeConfirmation.clientTag)))
    _ = try await ws.receive()
    ws.cancel(with: .normalClosure, reason: nil)
}

private actor AsyncPauseGate {
    private var paused = false
    private var released = false
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseOnce() async {
        guard !paused, !released else { return }
        paused = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
    }

    func waitUntilPaused() async {
        if paused {
            return
        }
        await withCheckedContinuation { pausedWaiter = $0 }
    }

    func release() {
        released = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

func makeLoopbackConnectionCheckEngine(
    clientKey: NoisePrivateKey,
    tailnetPort: UInt16,
    dualWSSPort: UInt16
) -> ConnectionCheckEngine {
    ConnectionCheckEngine(
        tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "127.0.0.1", port: tailnetPort) },
        probeQUIC: { host, targetPort, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: clientKey)
            let result = try await transport.probe(
                host: host,
                port: targetPort,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        },
        probeDualWSS: { _, auth, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let endpoint = try DualWebSocketEndpoint(loopbackPort: dualWSSPort, auth: auth)
            let transport = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            let result = try await transport.probe(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        }
    )
}

#if os(macOS)
    private func makeTestBinaryProvider(
        sha256Hex: String,
        cacheDir: URL,
        archiveBytes: Data
    ) throws -> DefaultCloudflaredBinaryProvider {
        let archiveURL = try #require(URL(string: "https://example.com/cloudflared.tgz"))
        return DefaultCloudflaredBinaryProvider(
            artifact: CloudflaredBinaryArtifact(
                version: "test-1",
                archiveURL: archiveURL,
                archiveSHA256Hex: sha256Hex
            ),
            bundledURL: nil,
            cacheDirectory: cacheDir,
            downloader: StaticArchiveDownloader(data: archiveBytes)
        )
    }

    private struct StaticArchiveDownloader: CloudflaredArchiveDownloader {
        let data: Data
        func downloadArchive(from _: URL) async throws(NetworkAdapterError) -> Data {
            data
        }
    }

    private final class StubCloudflaredHandle: CloudflaredProcessHandle {
        let stderrLines: AsyncStream<String>
        private let exitContinuation: Mutex<CheckedContinuation<Int32, Never>?> = Mutex(nil)
        private let exited = Mutex<Bool>(false)

        init(lines: [String]) {
            stderrLines = AsyncStream { continuation in
                for line in lines {
                    continuation.yield(line)
                }
            }
        }

        func terminate() async {
            let pending = exitContinuation.withLock { current -> CheckedContinuation<Int32, Never>? in
                exited.withLock { $0 = true }
                let value = current
                current = nil
                return value
            }
            pending?.resume(returning: 0)
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                if exited.withLock({ $0 }) {
                    continuation.resume(returning: 0)
                } else {
                    exitContinuation.withLock { $0 = continuation }
                }
            }
        }
    }

    private final class RecordingCloudflaredRunner: CloudflaredProcessRunning {
        private let launches = Mutex<[CloudflaredProcessLaunch]>([])
        private let stderrLines: [String]

        init(stderrLines: [String]) {
            self.stderrLines = stderrLines
        }

        var recordedLaunches: [CloudflaredProcessLaunch] {
            launches.withLock { $0 }
        }

        func launch(_ request: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            launches.withLock { $0.append(request) }
            return StubCloudflaredHandle(lines: stderrLines)
        }
    }

    private func makeMockCloudflaredTarball(in root: URL) throws -> Data {
        let fm = FileManager.default
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let fakeBin = srcDir.appendingPathComponent("cloudflared")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeBin)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)
        let archiveURL = root.appendingPathComponent("mock-cloudflared.tgz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archiveURL.path, "-C", srcDir.path, "cloudflared"]
        try tar.run()
        tar.waitUntilExit()
        return try Data(contentsOf: archiveURL)
    }
#endif
