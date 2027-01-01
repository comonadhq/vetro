import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroClient

@Suite("An old widget reaches a Mac that has a new address", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct NearbyPowerIntentTests {
    enum Process: CaseIterable {
        case openApp
        case noApp
    }

    @Test(
        "Lock finds the Mac nearby, with the app and without it [control:quick-nearby-widget]",
        arguments: FullRun.isOn ? Process.allCases : [.noApp]
    )
    func lockFindsTheMac(process: Process) async throws {
        let mac = NoisePrivateKey()
        let phone = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: mac,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phone.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        let locks = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            locks.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let record = try DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(mac.publicKey.hexString.prefix(16)),
            port: port,
            endpoint: .hostPort(host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port)))
        )
        let nearbyMacs: NearbyMacUpdates = { AsyncStream { $0.yield([record]) } }
        let fixture = try await VetroPowerIntentsTests().makeStoreFixture(
            hostName: "Studio Mac",
            hostPublicKey: mac.publicKey,
            clientStaticKey: phone,
            endpoints: ["lan://192.0.2.1:47800"]
        )
        defer { fixture.tearDown() }

        let result: OSSurfacePowerExecutionResult
        switch process {
        case .openApp:
            fixture.store.searchNearbyMacs = nearbyMacs
            fixture.store.isProtectedDataAvailable = { true }
            result = await fixture.store.handleOSSurfacePowerRequest(
                OSSurfacePowerRequest(hostID: fixture.hostID, action: .lock, source: .appIntent)
            )
        case .noApp:
            result = await OSSurfacePowerCoordinator.makeLiveFallback(dependencies: FallbackPowerDependencies(
                authorizationState: {
                    PowerAuthorizationState(isAppLocked: false, lockGeneration: 0, isProtectedDataAvailable: true)
                },
                hostStore: fixture.store.hostStore,
                identityStore: fixture.store.identityStore,
                authStore: fixture.store.cloudflareAuthStore,
                entitlementAdapter: fixture.store.entitlementAdapter,
                snapshotStore: fixture.snapshotStore,
                reloadTimelines: {},
                shortPowerSender: nil,
                nearbyMacs: nearbyMacs,
                deviceLock: DeviceLockWatch(center: NotificationCenter())
            )).runPowerIntent(hostID: fixture.hostID, action: .lock)
        }

        #expect(result == .succeeded(
            HostPowerUpdate(hostID: fixture.hostID, hostName: "Studio Mac", powerState: .locked)
        ))
        #expect(locks.withLock(\.self) == 1)
        await server.stop()
    }
}
