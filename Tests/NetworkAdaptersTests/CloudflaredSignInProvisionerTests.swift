import CryptoKit
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    @Suite(
        "Cloudflared Sign-In Provisioner, Local Named Tunnel, and Live Policy Eviction",
        .serialized,
        .timeLimit(.minutes(1))
    )
    struct CloudflaredSignInProvisionerTests {
        @Test(
            "Sign-in provisions tunnel, checks Access, and deletes cert.pem [control:cf-zero-api-token]"
        )
        func signInProvisionsTunnelChecksAccessAndDeletesCertPEM() async throws {
            let stagingRoot = try makeTempStagingRoot(prefix: "vetro-cf-test")
            defer { try? FileManager.default.removeItem(at: stagingRoot) }

            let tunnelID = "11111111-2222-3333-4444-555555555555"
            let secret = Data(repeating: 0x33, count: 32).base64EncodedString()
            let signInURL =
                "https://dash.cloudflare.com/argotunnel?aud=&callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Ftok123"
            let pem = makeFakeOriginCertPEM(
                zoneID: "zone-abc",
                accountID: "acct-xyz",
                apiToken: "ephemeral-api-token-99"
            )
            let runner = ScriptedProvisioningRunner(
                onLogin: { launch in
                    try writeStagedCertPEM(pem, for: launch)
                    return (
                        lines: ["A browser window should have opened at the following URL:", signInURL],
                        exitCode: 0
                    )
                },
                onCreate: { launch in
                    try writeStagedCredJSON(accountTag: "acct-xyz", secret: secret, tunnelID: tunnelID, for: launch)
                    return (lines: [#"{"id":"\#(tunnelID)","name":"studio-mac-vetro"}"#], exitCode: 0)
                },
                onRouteDNS: { _ in
                    (lines: ["Added CNAME studio-mac-vetro.example.com"], exitCode: 0)
                }
            )
            let apiClient = FakeCloudflareAPIClient(
                zoneNameResult: .success("example.com"),
                accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109)
            )
            let provisioner = makeTestProvisioner(runner: runner, apiClient: apiClient, stagingRoot: stagingRoot)

            let capturedURLs = Mutex<[URL]>([])
            let result = try await provisioner.signInAndProvision(
                preferredSubdomain: CloudflareTunnelName.vetroTunnel(deviceName: "Studio Mac"),
                onSignInURL: { url in capturedURLs.withLock { $0.append(url) } },
                onPhaseChange: { _ in }
            )

            #expect(capturedURLs.withLock { $0 }.map(\.absoluteString) == [signInURL])
            #expect(result.tunnelID == tunnelID)
            #expect(result.tunnelName == "studio-mac-vetro")
            #expect(result.hostname == "studio-mac-vetro.example.com")
            #expect(result.zoneName == "example.com")
            #expect(result.credentials.tunnelID == tunnelID)
            #expect(result.accessCapability == .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109))
            #expect(apiClient.recordedTokens == ["ephemeral-api-token-99", "ephemeral-api-token-99"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)
            #expect(try !result.credentials.encodedJSONString().contains("ephemeral-api-token-99"))
        }

        @Test("Sign-in deletes cert.pem on route DNS failure and retries create once on name collision")
        func signInDeletesCertOnFailureAndRetriesCreateCollision() async throws {
            let stagingRoot = try makeTempStagingRoot(prefix: "vetro-cf-fail")
            defer { try? FileManager.default.removeItem(at: stagingRoot) }

            let tunnelID = "22222222-3333-4444-5555-666666666666"
            let secret = Data(repeating: 0x77, count: 32).base64EncodedString()
            let pem = makeFakeOriginCertPEM(zoneID: "zone-1", accountID: "acct-1", apiToken: "secret-api-tok-fail")
            let createAttempts = Mutex<[String]>([])
            let runner = ScriptedProvisioningRunner(
                onLogin: { launch in
                    try writeStagedCertPEM(pem, for: launch)
                    return (lines: [], exitCode: 0)
                },
                onCreate: { launch in
                    let name = try #require(launch.arguments.last)
                    let attempt = createAttempts.withLock { list -> Int in
                        list.append(name)
                        return list.count
                    }
                    if attempt == 1 {
                        return (lines: ["failed to create tunnel: tunnel with name already exists"], exitCode: 1)
                    }
                    try writeStagedCredJSON(accountTag: "acct-1", secret: secret, tunnelID: tunnelID, for: launch)
                    return (lines: [#"{"id":"\#(tunnelID)","name":"\#(name)"}"#], exitCode: 0)
                },
                onRouteDNS: { _ in (lines: ["Failed to add route: DNS error"], exitCode: 1) }
            )
            let provisioner = makeTestProvisioner(
                runner: runner,
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
                ),
                stagingRoot: stagingRoot
            )

            await #expect(throws: CloudflareSignInFailure.dnsRouteFailed) {
                _ = try await provisioner.signInAndProvision(
                    preferredSubdomain: CloudflareTunnelName.vetroTunnel(deviceName: "Studio Mac"),
                    onSignInURL: { _ in },
                    onPhaseChange: { _ in }
                )
            }
            let names = createAttempts.withLock { $0 }
            #expect(names.count == 2)
            #expect(names[0] == "studio-mac-vetro")
            #expect(names[1].hasPrefix("studio-mac-vetro-"))
            #expect(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)
        }

        @Test("Cancelling browser sign-in terminates cloudflared and removes staging directory")
        func cancellingBrowserSignInTerminatesChildAndCleansStagingDir() async throws {
            let stagingRoot = try makeTempStagingRoot(prefix: "vetro-cf-cancel")
            defer { try? FileManager.default.removeItem(at: stagingRoot) }

            let handle = BlockingLoginHandle()
            let runner = BlockingLoginRunner(handle: handle)
            let provisioner = makeTestProvisioner(
                runner: runner,
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
                ),
                stagingRoot: stagingRoot
            )

            let signInTask = Task {
                try await provisioner.signInAndProvision(
                    preferredSubdomain: CloudflareTunnelName.vetroTunnel(deviceName: "Studio Mac"),
                    onSignInURL: { _ in },
                    onPhaseChange: { _ in }
                )
            }
            await handle.waitUntilLaunched()
            signInTask.cancel()

            await #expect(throws: CloudflareSignInFailure.signInCancelled) {
                _ = try await signInTask.value
            }
            #expect(handle.wasTerminated)
            #expect(try FileManager.default.contentsOfDirectory(atPath: stagingRoot.path).isEmpty)
        }

        @Test("Locally-managed Named Tunnel keeps TUNNEL_CRED_CONTENTS in env, writes non-secret YAML, and cleans up")
        func locallyManagedNamedTunnelKeepsSecretsOutOfArgsAndConfig() async throws {
            let runner = ProvisioningRecordingSupervisorRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: StaticProvisioningBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            let secret = Data(repeating: 0x55, count: 32).base64EncodedString()
            let creds = try CloudflareTunnelCredentials(
                accountTag: "acct-999",
                tunnelSecret: secret,
                tunnelID: "33333333-4444-5555-6666-777777777777"
            )
            let hostname = try #require(CloudflareHostname(validating: "studio-mac-vetro.example.com"))
            let route = try await supervisor.startLocallyManagedNamedTunnel(
                hostname: hostname,
                credentials: creds,
                loopbackPort: 41779
            )
            #expect(route == .cloudflareNamedTunnel(hostname: "studio-mac-vetro.example.com"))

            let launch = try #require(runner.recordedLaunches.last)
            let expectedCredsJSON = try creds.encodedJSONString()
            #expect(launch.environment["TUNNEL_CRED_CONTENTS"] == expectedCredsJSON)
            #expect(!launch.arguments.contains(secret))
            #expect(!launch.arguments.contains(expectedCredsJSON))
            #expect(launch.arguments.last == creds.tunnelID)

            let configFlagIdx = try #require(launch.arguments.firstIndex(of: "--config"))
            let configPath = launch.arguments[configFlagIdx + 1]
            let configText = try String(contentsOfFile: configPath, encoding: .utf8)
            #expect(configText.contains("hostname: studio-mac-vetro.example.com"))
            #expect(configText.contains("service: http://127.0.0.1:41779"))
            #expect(configText.contains("service: http_status:404"))
            #expect(!configText.contains(secret))

            await supervisor.stop()
            #expect(!FileManager.default.fileExists(atPath: configPath))
        }
    }

    extension CloudflaredSignInProvisionerTests {
        @Test("Applying a Cloudflare Access policy live disconnects active unauthenticated Named Tunnel sessions")
        func applyingAccessPolicyDisconnectsPrePolicyNamedSession() async throws {
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let peerStore = InMemoryPeerStore()
            try await peerStore.savePeer(
                PairedPeer(id: "p1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
            )
            let server = HostDualWebSocketServer(
                hostStaticKey: hostKey,
                peerStore: peerStore,
                routeMode: .namedTunnel(accessValidator: nil),
                clock: { 1_800_000_000 }
            )
            let port = try await server.listen(port: 0)
            defer { Task { await server.stop() } }

            let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await client.close() } }
            let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .none)
            _ = try await client.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey.publicKey)
            #expect(await server.arbiter.waitForActiveSessionID() != nil)

            let jwk = try makeProvisionerTestES256Fixture(kid: "live-pol-1")
            let jwksData = try JSONSerialization.data(withJSONObject: ["keys": [jwk.jwk]])
            let policy = CloudflareAccessPolicy(
                teamDomain: "comonad.cloudflareaccess.com",
                requiredAudience: "vetro-aud",
                allowedEmails: ["owner@comonad.co.uk"]
            )
            let validator = try CloudflareAccessJWKSValidator(
                policy: policy,
                fetcher: StaticProvisionerJWKSFetcher(data: jwksData),
                clock: { 1_800_000_000 }
            )
            await server.setRouteMode(.namedTunnel(accessValidator: validator))
            #expect(await server.arbiter.activeSessionID == nil)

            let retryClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await retryClient.close() } }
            await #expect(throws: NetworkAdapterError.self) {
                _ = try await retryClient.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey.publicKey)
            }

            let jwt = try jwk.signOwnerJWT(email: "owner@comonad.co.uk")
            let authEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(jwt))
            _ = try await retryClient.connect(endpoint: authEndpoint, hostPublicKey: hostKey.publicKey)
            #expect(await server.arbiter.waitForActiveSessionID() != nil)
        }

        @Test("Applying Access policy live invalidates pre-upgraded WebSockets before Noise completion")
        func applyingAccessPolicyInvalidatesPreUpgradedPendingWebSocket() async throws {
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let peerStore = InMemoryPeerStore()
            try await peerStore.savePeer(
                PairedPeer(id: "p1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
            )
            let server = HostDualWebSocketServer(
                hostStaticKey: hostKey,
                peerStore: peerStore,
                routeMode: .namedTunnel(accessValidator: nil),
                clock: { 1_800_000_000 }
            )
            let port = try await server.listen(port: 0)
            defer { Task { await server.stop() } }

            let wsURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/control"))
            let openDelegate = WebSocketOpenWaitDelegate()
            let session = URLSession(configuration: .ephemeral, delegate: openDelegate, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let wsTask = session.webSocketTask(with: wsURL)
            wsTask.resume()
            try await openDelegate.waitUntilOpened()
            try await Task.sleep(for: .milliseconds(30))

            let validator = try makeProvisionerTestES256Fixture(kid: "live-pol-pending").makeAccessValidator()
            var handshake = try HandshakeState(
                pattern: .ik,
                role: .initiator,
                localStatic: clientKey,
                remoteStatic: hostKey.publicKey,
                prologue: HostQuicConfiguration.protocolPrologue
            )
            let wire = try HandshakeClientMessage.reconnect(noiseMessage1: handshake.writeMessage(payload: Data()))
                .encode()

            let (enteredGap, enteredGapCont) = AsyncStream<Void>.makeStream()
            let (releaseGap, releaseGapCont) = AsyncStream<Void>.makeStream()
            await server.setPolicyInvalidationHook {
                enteredGapCont.yield(())
                enteredGapCont.finish()
                for await _ in releaseGap {
                    break
                }
            }

            let applyTask = Task {
                await server.setRouteMode(.namedTunnel(accessValidator: validator))
            }
            for await _ in enteredGap {
                break
            }
            try? await wsTask.send(.data(wire))
            let received = try? await wsTask.receive()
            releaseGapCont.yield(())
            releaseGapCont.finish()
            await applyTask.value

            if let received,
               case let .data(respBytes) = received,
               let decoded = try? HandshakeServerResponse.decode(respBytes),
               case .accepted = decoded {
                Issue.record("pre-upgraded WebSocket must not be accepted during live Access policy apply")
            }
            #expect(await server.noiseHandshakeAttemptCount == 0)
            #expect(await server.arbiter.activeSessionID == nil)
        }

        @Test("DNS routing never passes --overwrite-dns and retries with a disambiguated hostname on conflict")
        func dnsRoutingNeverOverwritesAndRetriesDisambiguatedHostname() async throws {
            let stagingRoot = try makeTempStagingRoot(prefix: "vetro-cf-dns")
            defer { try? FileManager.default.removeItem(at: stagingRoot) }

            let tunnelID = "55555555-6666-7777-8888-999999999999"
            let secret = Data(repeating: 0x22, count: 32).base64EncodedString()
            let pem = makeFakeOriginCertPEM(zoneID: "zone-dns", accountID: "acct-dns", apiToken: "tok-dns")
            let dnsCalls = Mutex<[[String]]>([])
            let runner = ScriptedProvisioningRunner(
                onLogin: { launch in
                    try writeStagedCertPEM(pem, for: launch)
                    return (lines: [], exitCode: 0)
                },
                onCreate: { launch in
                    try writeStagedCredJSON(accountTag: "acct-dns", secret: secret, tunnelID: tunnelID, for: launch)
                    return (lines: [#"{"id":"\#(tunnelID)","name":"studio-mac-vetro"}"#], exitCode: 0)
                },
                onRouteDNS: { launch in
                    let attempt = dnsCalls.withLock { calls -> Int in
                        calls.append(launch.arguments)
                        return calls.count
                    }
                    if attempt == 1 {
                        return (lines: ["Failed to add route: code: 1003, record already exists"], exitCode: 1)
                    }
                    return (lines: ["Added CNAME"], exitCode: 0)
                }
            )
            let provisioner = makeTestProvisioner(
                runner: runner,
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
                ),
                stagingRoot: stagingRoot
            )

            let result = try await provisioner.signInAndProvision(
                preferredSubdomain: CloudflareTunnelName.vetroTunnel(deviceName: "Studio Mac"),
                onSignInURL: { _ in },
                onPhaseChange: { _ in }
            )
            let calls = dnsCalls.withLock { $0 }
            #expect(calls.count == 2)
            for args in calls {
                #expect(!args.contains("--overwrite-dns"))
            }
            #expect(calls[0].last == "studio-mac-vetro.example.com")
            let secondHost = try #require(calls[1].last)
            #expect(secondHost.hasPrefix("studio-mac-vetro-"))
            #expect(secondHost.hasSuffix(".example.com"))
            #expect(result.hostname == secondHost)
        }

        @Test("D40 Access probe requires valid success envelope and reports read-only list permission only")
        func accessProbeRequiresValidSuccessEnvelopeAndReportsListOnly() {
            let malformed = URLSessionCloudflareAPIClient.interpretAccessAppsProbeResponse(
                status: 200,
                data: Data("<html>ok</html>".utf8)
            )
            #expect(malformed == .manualDashboardSetupRequired(httpStatus: 200, apiCode: nil))

            let errorEnvelope = URLSessionCloudflareAPIClient.interpretAccessAppsProbeResponse(
                status: 200,
                data: Data(#"{"success":false,"errors":[{"code":9109}]}"#.utf8)
            )
            #expect(errorEnvelope == .manualDashboardSetupRequired(httpStatus: 200, apiCode: 9109))

            let validList = URLSessionCloudflareAPIClient.interpretAccessAppsProbeResponse(
                status: 200,
                data: Data(#"{"success":true,"result":[]}"#.utf8)
            )
            #expect(validList == .canListAccessApps)

            let forbidden = URLSessionCloudflareAPIClient.interpretAccessAppsProbeResponse(
                status: 403,
                data: Data(#"{"success":false,"errors":[{"code":10000}]}"#.utf8)
            )
            #expect(forbidden == .manualDashboardSetupRequired(httpStatus: 403, apiCode: 10000))
        }
    }

    extension CloudflaredSignInProvisionerTests {
        @Test("Overlapping live Access policy applies keep monotonic arbiter epoch so valid handshakes succeed")
        func overlappingAccessPolicyAppliesPreserveNewestArbiterEpoch() async throws {
            let fixture = try await makePairedNamedTunnelTestServer()
            let (server, port, hostKey, clientKey) = (fixture.server, fixture.port, fixture.hostKey, fixture.clientKey)
            defer { Task { await server.stop() } }

            let jwk1 = try makeProvisionerTestES256Fixture(kid: "overlap-1")
            let jwk2 = try makeProvisionerTestES256Fixture(kid: "overlap-2")
            let validator1 = try jwk1.makeAccessValidator()
            let validator2 = try jwk2.makeAccessValidator()

            let hookCalls = Mutex<Int>(0)
            let (firstEntered, firstEnteredCont) = AsyncStream<Void>.makeStream()
            let (releaseFirst, releaseFirstCont) = AsyncStream<Void>.makeStream()
            await server.setPolicyInvalidationHook {
                let count = hookCalls.withLock { value -> Int in
                    value += 1
                    return value
                }
                if count == 1 {
                    firstEnteredCont.yield(())
                    firstEnteredCont.finish()
                    for await _ in releaseFirst {
                        break
                    }
                }
            }

            let apply1 = Task { await server.setRouteMode(.namedTunnel(accessValidator: validator1)) }
            for await _ in firstEntered {
                break
            }
            await server.setRouteMode(.namedTunnel(accessValidator: validator2))
            releaseFirstCont.yield(())
            releaseFirstCont.finish()
            await apply1.value

            let staleListenerID = UUID()
            await server.arbiter.registerListenerEpoch(1, for: staleListenerID)
            await server.arbiter.advanceListenerEpoch(3, for: staleListenerID)
            await server.arbiter.advanceListenerEpoch(2, for: staleListenerID)
            #expect(await server.arbiter.isListenerEpochValid(listenerID: staleListenerID, epoch: 3))

            let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await client.close() } }
            let jwt2 = try jwk2.signOwnerJWT(email: "owner@comonad.co.uk")
            let endpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(jwt2))
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
            #expect(await server.arbiter.waitForActiveSessionID() != nil)
        }

        @Test("Listener replacement during live Access apply still evicts pre-policy active sessions")
        func listenerReplacementDoesNotSkipLiveAccessPolicyEviction() async throws {
            let fixture = try await makePairedNamedTunnelTestServer()
            let (server, port, hostKey, clientKey) = (fixture.server, fixture.port, fixture.hostKey, fixture.clientKey)
            defer { Task { await server.stop() } }

            let prePolicyClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await prePolicyClient.close() } }
            let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .none)
            _ = try await prePolicyClient.connect(endpoint: unauthEndpoint, hostPublicKey: hostKey.publicKey)
            #expect(await server.arbiter.waitForActiveSessionID() != nil)

            let jwk = try makeProvisionerTestES256Fixture(kid: "s17-replace")
            let validator = try jwk.makeAccessValidator()
            let (policyEntered, policyEnteredCont) = AsyncStream<Void>.makeStream()
            let (releasePolicy, releasePolicyCont) = AsyncStream<Void>.makeStream()
            await server.setPolicyInvalidationHook {
                policyEnteredCont.yield(())
                policyEnteredCont.finish()
                for await _ in releasePolicy {
                    break
                }
            }

            let applyTask = Task { await server.setRouteMode(.namedTunnel(accessValidator: validator)) }
            for await _ in policyEntered {
                break
            }
            let replacedPort = try await server.listen(port: 0)
            releasePolicyCont.yield(())
            releasePolicyCont.finish()
            await applyTask.value

            #expect(await server.arbiter.activeSessionID == nil)

            let validClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await validClient.close() } }
            let jwt = try jwk.signOwnerJWT(email: "owner@comonad.co.uk")
            let authEndpoint = try DualWebSocketEndpoint(loopbackPort: replacedPort, auth: .accessJWT(jwt))
            _ = try await validClient.connect(endpoint: authEndpoint, hostPublicKey: hostKey.publicKey)
            #expect(await server.arbiter.waitForActiveSessionID() != nil)
        }
    }
#endif
