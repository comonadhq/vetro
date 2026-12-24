import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    private final class GatedTerminateHandle: CloudflaredProcessHandle, @unchecked Sendable {
        let stderrLines: AsyncStream<String> = AsyncStream { $0.finish() }
        private let onTerminate: (@Sendable () async -> Void)?
        private let exitStream: AsyncStream<Int32>
        private let exitCont: AsyncStream<Int32>.Continuation

        init(onTerminate: (@Sendable () async -> Void)? = nil) {
            self.onTerminate = onTerminate
            let (stream, cont) = AsyncStream<Int32>.makeStream()
            exitStream = stream
            exitCont = cont
        }

        func waitUntilExit() async -> Int32 {
            for await code in exitStream {
                return code
            }
            return 0
        }

        func terminate() async {
            if let onTerminate {
                await onTerminate()
            }
            exitCont.yield(0)
            exitCont.finish()
        }
    }

    private final class TwoStartSupervisorRunner: CloudflaredProcessRunning, @unchecked Sendable {
        let onFirstTerminate: @Sendable () async -> Void
        private let state = Mutex<[CloudflaredProcessLaunch]>([])

        init(onFirstTerminate: @escaping @Sendable () async -> Void) {
            self.onFirstTerminate = onFirstTerminate
        }

        var launches: [CloudflaredProcessLaunch] {
            state.withLock { $0 }
        }

        func launch(_ request: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            let count = state.withLock { list -> Int in
                list.append(request)
                return list.count
            }
            return GatedTerminateHandle(onTerminate: count == 1 ? onFirstTerminate : nil)
        }
    }

    private struct GatedSupervisorBinaryProvider: CloudflaredBinaryProviding {
        let onResolve: @Sendable () async -> Void

        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            await onResolve()
            return URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    @Suite("Cloudflare Live Access Policy Eviction Scoping", .serialized, .timeLimit(.minutes(1)))
    struct CloudflaredPolicyEvictionTests {
        @Test(
            "Delayed live Access apply preserves a session already authenticated under the new policy",
            .loopbackNetwork
        )
        func delayedPolicyApplyPreservesSessionAuthenticatedUnderNewPolicy() async throws {
            let fixture = try await makePairedNamedTunnelTestServer()
            let (server, hostKey, clientKey) = (fixture.server, fixture.hostKey, fixture.clientKey)
            defer { Task { await server.stop() } }

            let jwk = try makeProvisionerTestES256Fixture(kid: "s18-preserve")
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
            let validClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            defer { Task { await validClient.close() } }
            let jwt = try jwk.signOwnerJWT(email: "owner@comonad.co.uk")
            let authEndpoint = try DualWebSocketEndpoint(loopbackPort: replacedPort, auth: .accessJWT(jwt))
            _ = try await validClient.connect(endpoint: authEndpoint, hostPublicKey: hostKey.publicKey)
            let validSessionID = try #require(await server.arbiter.waitForActiveSessionID())

            releasePolicyCont.yield(())
            releasePolicyCont.finish()
            await applyTask.value

            #expect(await server.arbiter.activeSessionID == validSessionID)
        }

        @Test("Overlapping stop and start detaches old ingress directory before awaiting handle termination")
        func overlappingStopAndStartDetachesOldIngressDirectoryBeforeTerminate() async throws {
            let (enteredTerminate, enteredCont) = AsyncStream<Void>.makeStream()
            let (releaseTerminate, releaseCont) = AsyncStream<Void>.makeStream()
            let runner = TwoStartSupervisorRunner {
                enteredCont.yield(())
                enteredCont.finish()
                for await _ in releaseTerminate {
                    break
                }
            }
            let supervisor = CloudflaredSupervisor(
                binaryProvider: StaticProvisioningBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            defer { Task { await supervisor.stop() } }

            let creds = try CloudflareTunnelCredentials(
                accountTag: "acct-c3",
                tunnelSecret: Data(repeating: 0x33, count: 32).base64EncodedString(),
                tunnelID: "12345678-1234-1234-1234-1234567890ab"
            )
            let host = try #require(CloudflareHostname(validating: "c3-mac.example.com"))
            _ = try await supervisor.startLocallyManagedNamedTunnel(
                hostname: host,
                credentials: creds,
                loopbackPort: 41779
            )
            let configIdx1 = try #require(runner.launches[0].arguments.firstIndex(of: "--config"))
            let configDir1 = URL(fileURLWithPath: runner.launches[0].arguments[configIdx1 + 1])
                .deletingLastPathComponent()

            let stopTask = Task { await supervisor.stop() }
            for await _ in enteredTerminate {
                break
            }

            _ = try await supervisor.startLocallyManagedNamedTunnel(
                hostname: host,
                credentials: creds,
                loopbackPort: 41779
            )
            let configIdx2 = try #require(runner.launches[1].arguments.firstIndex(of: "--config"))
            let configDir2 = URL(fileURLWithPath: runner.launches[1].arguments[configIdx2 + 1])
                .deletingLastPathComponent()
            #expect(configDir1 != configDir2)

            releaseCont.yield(())
            releaseCont.finish()
            await stopTask.value

            #expect(!FileManager.default.fileExists(atPath: configDir1.path))
            #expect(FileManager.default.fileExists(atPath: configDir2.path))
        }

        @Test("Cancelling a tunnel start task during binary resolution aborts before launching cloudflared")
        func cancellingStartTaskDuringBinaryResolutionAbortsBeforeLaunchingProcess() async throws {
            let (enteredResolve, enteredCont) = AsyncStream<Void>.makeStream()
            let (releaseResolve, releaseCont) = AsyncStream<Void>.makeStream()
            let runner = TwoStartSupervisorRunner {}
            let supervisor = CloudflaredSupervisor(
                binaryProvider: GatedSupervisorBinaryProvider {
                    enteredCont.yield(())
                    enteredCont.finish()
                    for await _ in releaseResolve {
                        break
                    }
                },
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            defer { Task { await supervisor.stop() } }

            let creds = try CloudflareTunnelCredentials(
                accountTag: "acct-cancel",
                tunnelSecret: Data(repeating: 0x44, count: 32).base64EncodedString(),
                tunnelID: "abcdef12-3456-7890-abcd-ef1234567890"
            )
            let host = try #require(CloudflareHostname(validating: "cancel-mac.example.com"))
            let startTask = Task {
                try await supervisor.startLocallyManagedNamedTunnel(
                    hostname: host,
                    credentials: creds,
                    loopbackPort: 41779,
                    startEpoch: 1
                )
            }
            for await _ in enteredResolve {
                break
            }

            startTask.cancel()
            releaseCont.yield(())
            releaseCont.finish()

            await #expect(throws: NetworkAdapterError.connectionClosed) {
                _ = try await startTask.value
            }
            #expect(runner.launches.isEmpty)
        }
    }
#endif
