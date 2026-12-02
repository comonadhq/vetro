import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Tailscale Address Classifier and LocalAPI Discovery")
struct TailscaleLocalAPITests {
    @Test(
        "TailscaleAddressClassifier identifies CGNAT IPv4, IPv4-mapped IPv6, and Tailscale ULA IPv6",
        arguments: [
            ("100.64.0.0", true),
            ("100.64.0.1", true),
            ("100.100.100.100", true),
            ("100.127.255.255", true),
            ("::ffff:100.80.12.5", true),
            ("::ffff:6450:0c05", true),
            ("fd7a:115c:a1e0::1", true),
            ("[fd7a:115c:a1e0::42]%utun4", true),
            ("100.63.255.255", false),
            ("100.128.0.0", false),
            ("192.168.1.42", false),
            ("127.0.0.1", false),
            ("::1", false),
            ("::ffff:192.168.1.42", false),
            ("fe80::1", false),
            ("fd7a:115c:a1e1::1", false)
        ]
    )
    func addressClassifierDistinguishesTailscaleRanges(address: String, expected: Bool) {
        #expect(TailscaleAddressClassifier.isTailscaleIPAddress(address) == expected)
    }

    @Test("Bracketed IPv6 Tailscale and LAN TransportRoutes round-trip cleanly")
    func ipv6TransportRoutesRoundTrip() throws {
        let tailscaleV6 = try TransportRoute.parse("ts://[fd7a:115c:a1e0::1]:7443")
        #expect(tailscaleV6 == .tailscaleDirect(host: "fd7a:115c:a1e0::1", port: 7443))
        #expect(tailscaleV6.canonicalString == "ts://[fd7a:115c:a1e0::1]:7443")
        #expect(try TransportRoute.parse(tailscaleV6.canonicalString) == tailscaleV6)

        let lanV6 = try TransportRoute.parse("lan://[fe80::1]:7443")
        #expect(lanV6 == .localNetwork(host: "fe80::1", port: 7443))
        #expect(lanV6.canonicalString == "lan://[fe80::1]:7443")
    }

    @Test("TailscaleLocalAPIDiscovery resolves Standalone, Group Container, and Unix socket layouts")
    func localAPIDiscoveryResolvesAllMacOSLayouts() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-ts-discovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let standaloneDir = baseDir.appendingPathComponent("standalone", isDirectory: true)
        try FileManager.default.createDirectory(at: standaloneDir, withIntermediateDirectories: true)
        try "41112\n".write(to: standaloneDir.appendingPathComponent("ipnport"), atomically: true, encoding: .utf8)
        try "secret-standalone-token\n".write(
            to: standaloneDir.appendingPathComponent("sameuserproof-41112"),
            atomically: true,
            encoding: .utf8
        )
        let standaloneEndpoint = TailscaleLocalAPIDiscovery.discoverEndpoint(
            searchDirectories: [standaloneDir],
            unixSocketPaths: []
        )
        #expect(standaloneEndpoint == .loopbackHTTP(port: 41112, token: "secret-standalone-token"))

        let groupDir = baseDir.appendingPathComponent("group.tailscale", isDirectory: true)
        try FileManager.default.createDirectory(at: groupDir, withIntermediateDirectories: true)
        try Data().write(to: groupDir.appendingPathComponent("sameuserproof-41234-group-token-xyz"))
        let groupEndpoint = TailscaleLocalAPIDiscovery.discoverEndpoint(
            searchDirectories: [groupDir],
            unixSocketPaths: []
        )
        #expect(groupEndpoint == .loopbackHTTP(port: 41234, token: "group-token-xyz"))

        let fakeSocketPath = baseDir.appendingPathComponent("tailscaled.sock").path
        try Data().write(to: URL(fileURLWithPath: fakeSocketPath))
        let socketEndpoint = TailscaleLocalAPIDiscovery.discoverEndpoint(
            searchDirectories: [baseDir.appendingPathComponent("missing")],
            unixSocketPaths: [fakeSocketPath]
        )
        #expect(socketEndpoint == .unixSocket(path: fakeSocketPath))
    }

    @Test("LoopbackTailscaleLocalAPIClient sends Sec-Tailscale and Basic auth and parses status and whois")
    func loopbackHTTPClientSendsHeadersAndParsesStatusAndWhois() async throws {
        let token = "localapi-proof-token-42"
        let server = try await FakeLocalAPIHTTPServer.start(
            expectedToken: token,
            statusJSON: """
            {
              "BackendState": "Running",
              "Self": {
                "TailscaleIPs": ["100.80.12.5", "fd7a:115c:a1e0::5"],
                "DNSName": "studio-mac.tailnet.ts.net.",
                "Online": true
              }
            }
            """,
            whoisJSON: """
            {
              "Node": {
                "ID": 99,
                "StableID": "node-stable-1",
                "Tags": ["tag:mobile"],
                "Expired": false
              },
              "UserProfile": {
                "LoginName": "alex@example.com"
              }
            }
            """
        )
        defer { Task { await server.stop() } }

        let client = LoopbackTailscaleLocalAPIClient(port: server.port, token: token)
        let route = try await client.discoverTailscaleRoute(port: 7443)
        #expect(route == .tailscaleDirect(host: "100.80.12.5", port: 7443))

        let peer = try await client.whois(remoteAddress: "100.80.12.9")
        #expect(peer == TailscalePeerIdentity(
            nodeID: "node-stable-1",
            loginName: "alex@example.com",
            tags: ["tag:mobile"],
            isOnline: true
        ))

        let badClient = LoopbackTailscaleLocalAPIClient(port: server.port, token: "wrong-token")
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await badClient.fetchSelfStatus()
        }
    }

    @Test("SystemTailscaleLocalAPIClient falls through stale proof files to live loopback endpoint")
    func systemClientFallsThroughStaleProofToLiveEndpoint() async throws {
        let token = "live-token-99"
        let server = try await FakeLocalAPIHTTPServer.start(
            expectedToken: token,
            statusJSON: """
            {
              "BackendState": "Running",
              "Self": {
                "TailscaleIPs": ["100.88.1.2"],
                "Online": true
              }
            }
            """,
            whoisJSON: "{}"
        )
        defer { Task { await server.stop() } }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-ts-fallthrough-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try "1\n".write(to: tempDir.appendingPathComponent("ipnport"), atomically: true, encoding: .utf8)
        try "stale-token\n".write(
            to: tempDir.appendingPathComponent("sameuserproof-1"),
            atomically: true,
            encoding: .utf8
        )
        try Data().write(to: tempDir.appendingPathComponent("sameuserproof-\(server.port)-\(token)"))

        let client = SystemTailscaleLocalAPIClient(
            searchDirectories: [tempDir],
            unixSocketPaths: [],
            timeoutSeconds: 1.0
        )
        let route = try await client.discoverTailscaleRoute(port: 7443)
        #expect(route == .tailscaleDirect(host: "100.88.1.2", port: 7443))
    }
}

private actor FakeLocalAPIHTTPServer {
    let port: UInt16
    private let listener: NWListener
    private let queue: DispatchQueue

    private init(port: UInt16, listener: NWListener, queue: DispatchQueue) {
        self.port = port
        self.listener = listener
        self.queue = queue
    }

    static func start(
        expectedToken: String,
        statusJSON: String,
        whoisJSON: String
    ) async throws -> FakeLocalAPIHTTPServer {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.localapi")
        let listener = try NWListener(using: .tcp, on: .any)
        let expectedAuth = "Basic \(Data(":\(expectedToken)".utf8).base64EncodedString())"
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                let rawRequest = data.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
                let response = makeHTTPResponse(
                    rawRequest: rawRequest,
                    expectedAuth: expectedAuth,
                    statusJSON: statusJSON,
                    whoisJSON: whoisJSON
                )
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        return FakeLocalAPIHTTPServer(port: port, listener: listener, queue: queue)
    }

    func stop() {
        listener.cancel()
    }
}

private func makeHTTPResponse(
    rawRequest: String,
    expectedAuth: String,
    statusJSON: String,
    whoisJSON: String
) -> String {
    let lines = rawRequest.components(separatedBy: "\r\n")
    let requestLine = lines.first ?? ""
    let headers = Dictionary(
        uniqueKeysWithValues: lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else {
                return nil
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return (key, value)
        }
    )
    if headers["sec-tailscale"] != "localapi" || headers["authorization"] != expectedAuth {
        return formatJSONResponse(status: "403 Forbidden", body: #"{"error":"forbidden"}"#)
    }
    if requestLine.contains("GET /localapi/v0/status") {
        return formatJSONResponse(status: "200 OK", body: statusJSON)
    }
    if requestLine.contains("GET /localapi/v0/whois?") {
        return formatJSONResponse(status: "200 OK", body: whoisJSON)
    }
    return formatJSONResponse(status: "404 Not Found", body: #"{"error":"not found"}"#)
}

private func formatJSONResponse(status: String, body: String) -> String {
    "HTTP/1.1 \(status)\r\n"
        + "Content-Type: application/json\r\n"
        + "Content-Length: \(body.utf8.count)\r\n"
        + "Connection: close\r\n\r\n"
        + body
}

@Suite("Host Tailscale Displaced Session Policy Rollback", .timeLimit(.minutes(1)))
struct HostTailscalePolicyRollbackTests {
    @Test("Policy denial during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func policyDenialDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "alice@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == nil)
        #expect(await fixture.server.activePeerPublicKey == nil)
    }

    @Test("Offline whois during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func offlineWhoisDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.localAPI.setOnline(false)
        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == nil)
        #expect(await fixture.server.activePeerPublicKey == nil)
    }

    @Test("Valid policy recheck during same-key LAN reconnect ready send still restores Tailscale session on rollback")
    func allowedPolicyRecheckDuringDisplacedLANReconnectRestoresTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == fixture.initialSessionID)
        #expect(await fixture.server.activeConnection?.transportKind == .tailscaleDirect)
        #expect(await fixture.server.activePeerPublicKey == fixture.clientKey.publicKey)
    }

    private func makeDisplacedTailscaleFixture(loginName: String) async throws -> DisplacedTailscaleFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let localAPI = MutableWhoisLocalAPIClient(loginName: loginName, isOnline: true)
        let simulatedRemote = Mutex<String>("100.80.12.10")
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailscaleLocalAPIClient: localAPI,
            tailscalePeerPolicy: .anyOnlineTailnetPeer,
            remoteAddressExtractor: { _ in simulatedRemote.withLock { $0 } }
        )
        let port = try await server.listen(port: 0)
        let tailscaleClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await tailscaleClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let initialSessionID = try #require(await server.activeSessionID)
        try #require(await server.activeConnection?.transportKind == .tailscaleDirect)

        simulatedRemote.withLock { $0 = "192.168.1.50" }
        let readyGate = ReadyDeliveryGate()
        await server.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            await readyGate.enterAndWait()
            throw .connectionClosed
        }
        return DisplacedTailscaleFixture(
            hostKey: hostKey,
            clientKey: clientKey,
            server: server,
            localAPI: localAPI,
            tailscaleClient: tailscaleClient,
            lanClient: ClientQuicTransport(clientStaticKey: clientKey),
            readyGate: readyGate,
            port: port,
            initialSessionID: initialSessionID
        )
    }
}

private struct DisplacedTailscaleFixture: Sendable {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let server: HostQuicServer
    let localAPI: MutableWhoisLocalAPIClient
    let tailscaleClient: ClientQuicTransport
    let lanClient: ClientQuicTransport
    let readyGate: ReadyDeliveryGate
    let port: UInt16
    let initialSessionID: UUID

    func tearDown() async {
        await readyGate.release()
        await lanClient.close()
        await tailscaleClient.close()
        await server.stop()
    }
}

private actor MutableWhoisLocalAPIClient: TailscaleLocalAPIClient {
    private let loginName: String
    private var isOnline: Bool

    init(loginName: String, isOnline: Bool) {
        self.loginName = loginName
        self.isOnline = isOnline
    }

    func setOnline(_ online: Bool) {
        isOnline = online
    }

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        TailscaleSelfStatus(backendState: "Running", tailscaleIPs: ["100.80.12.5"], isOnline: true)
    }

    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        TailscalePeerIdentity(nodeID: "node-1", loginName: loginName, isOnline: isOnline)
    }
}

private actor ReadyDeliveryGate {
    private var entered = false
    private var released = false
    private var enteredWaiter: CheckedContinuation<Bool, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume(returning: true)
        enteredWaiter = nil
        guard !released else {
            return
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.release()
        }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
        timer.cancel()
    }

    func waitUntilEntered() async -> Bool {
        if entered {
            return true
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.timeoutEnterWaiter()
        }
        let result = await withCheckedContinuation { continuation in
            if entered {
                continuation.resume(returning: true)
            } else {
                enteredWaiter = continuation
            }
        }
        timer.cancel()
        return result
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    private func timeoutEnterWaiter() {
        enteredWaiter?.resume(returning: false)
        enteredWaiter = nil
    }
}
