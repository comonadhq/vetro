import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    @Suite("Cloudflare Live Access Policy Eviction Scoping", .serialized, .timeLimit(.minutes(1)))
    struct CloudflaredPolicyEvictionTests {
        @Test("Delayed live Access apply preserves a session already authenticated under the new policy")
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
    }
#endif
