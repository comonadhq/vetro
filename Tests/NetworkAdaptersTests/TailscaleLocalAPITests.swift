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

@Suite("ConnectionCheckEngine Deadlines, Entitlement, and Staggered Probes")
struct ConnectionCheckEngineTests {
    @Test("ConnectionCheckEngine bounds stalled DNS resolution to route timeout and honors cancellation")
    func stalledDNSResolutionRespectsRouteTimeout() async {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                        continuation.resume(returning: ["192.168.1.20"])
                    }
                }
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in
                5
            }
        )
        let start = ContinuousClock.now
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "stalled.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.1
        )
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(500))
        #expect(result.status == .unreachable(reason: "Connection timed out."))

        let combinedEngine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                try? await Task.sleep(for: .milliseconds(80))
                return ["192.168.1.20"]
            },
            probeQUIC: { _, _, _, timeoutSeconds throws(NetworkAdapterError) in
                #expect(timeoutSeconds <= 0.04)
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                        continuation.resume()
                    }
                }
                return 5
            }
        )
        let combinedStart = ContinuousClock.now
        let combinedResult = await combinedEngine.diagnoseRoute(
            .localNetwork(host: "slow-then-stall.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.1
        )
        let combinedElapsed = ContinuousClock.now - combinedStart
        #expect(combinedElapsed < .milliseconds(500))
        #expect(combinedResult.status == .unreachable(reason: "Connection timed out."))
    }

    @Test("ConnectionCheckEngine resumes caller at deadline before slow synchronous cancellation handler finishes")
    func deadlineReturnsBeforeSlowSynchronousCancellationHandler() async {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { _ in
                await withTaskCancellationHandler {
                    try? await Task.sleep(for: .seconds(5))
                    return ["192.168.1.20"]
                } onCancel: {
                    Thread.sleep(forTimeInterval: 0.25)
                }
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in
                5
            }
        )
        let start = ContinuousClock.now
        let result = await engine.diagnoseRoute(
            .localNetwork(host: "slow-cancel.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.05
        )
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(180))
        #expect(result.status == .unreachable(reason: "Connection timed out."))
    }

    @Test("ConnectionCheckEngine rechecks Personal entitlement before each Tailscale address probe")
    func rechecksPersonalEntitlementBeforeEachTailscaleAddressProbe() async {
        let hostKey = NoisePrivateKey().publicKey
        let hasPersonal = Mutex(true)
        let probedHosts = Mutex<[String]>([])
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "dual-ts.ts.net" ? ["100.80.12.5", "100.80.12.6"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.5" {
                    hasPersonal.withLock { $0 = false }
                    throw .connectionFailed("first IP unreachable")
                }
                return 4
            }
        )
        let result = await engine.diagnoseRoute(
            .tailscaleDirect(host: "dual-ts.ts.net", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: { hasPersonal.withLock { $0 } },
            timeoutSeconds: 2.0
        )
        #expect(probedHosts.withLock { $0 } == ["100.80.12.5"])
        if case .tierRestricted = result.status {
        } else {
            Issue.record("Expected .tierRestricted after entitlement lapsed before second Tailscale IP")
        }
    }

    @Test(
        "ConnectionCheckEngine staggers multi-address probes under shared deadline without cancelling slow first probe"
    )
    func staggeredProbesAllowSlowFirstAddressToSucceedWithinSharedDeadline() async {
        let hostKey = NoisePrivateKey().publicKey
        let slowPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "slow-primary.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    do {
                        try await Task.sleep(for: .milliseconds(260))
                    } catch {
                        throw .connectionClosed
                    }
                    return 7
                }
                throw .connectionFailed("secondary down")
            }
        )
        let slowPrimaryResult = await slowPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "slow-primary.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.40
        )
        #expect(slowPrimaryResult.status == .reachable(latencyMs: 7))

        let blackholedPrimaryEngine = ConnectionCheckEngine(
            hostAddressResolver: { host in
                host == "blackhole.local" ? ["192.168.1.99", "192.168.1.44"] : []
            },
            probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    do {
                        try await Task.sleep(for: .seconds(5))
                    } catch {
                        throw .connectionClosed
                    }
                    return 99
                }
                return 3
            }
        )
        let start = ContinuousClock.now
        let fallbackResult = await blackholedPrimaryEngine.diagnoseRoute(
            .localNetwork(host: "blackhole.local", port: 54321),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 2.0
        )
        let elapsed = ContinuousClock.now - start
        #expect(fallbackResult.status == .reachable(latencyMs: 3))
        #expect(elapsed < .seconds(1))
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
