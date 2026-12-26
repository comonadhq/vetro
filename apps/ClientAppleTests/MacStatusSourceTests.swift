import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("Mac Status Sources", .timeLimit(.minutes(1)))
@MainActor
struct MacStatusSourceTests {
    @Test("A refresh finds a Mac that has a new address in this network [control:widget-refresh-nearby]")
    func refreshFindsAMovedMac() async throws {
        let macKey = NoisePrivateKey()
        let phoneKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: macKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phoneKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        let reading = try Self.sample(disk: 212)
        await arbiter.setStatusHandler { reading }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let fixture = try await VetroPowerIntentsTests().makeStoreFixture(
            hostName: "Studio Mac",
            hostPublicKey: macKey.publicKey,
            clientStaticKey: phoneKey,
            endpoints: ["lan://192.0.2.1:47800"]
        )
        defer { fixture.tearDown() }
        let nearby = try [NoisePrivateKey().publicKey, macKey.publicKey].map { key in
            try Self.nearbyMac(key: key, port: port)
        }
        fixture.store.isProtectedDataAvailable = { true }
        fixture.store.hostStatusOverride = nil
        fixture.store.searchNearbyMacs = {
            AsyncStream { search in
                search.yield([])
                search.yield(nearby)
            }
        }

        await fixture.store.refreshHostStatus(hostID: fixture.hostID)
        let record = WidgetMacStatusStore(backend: fixture.snapshotStore.backend).record(for: fixture.hostID)
        #expect(record.reading?.diskAvailableBytes == 212)
        #expect(record.noAnswerAtUnixSeconds == nil)
        await server.stop()
    }

    @Test("The sample of an open Session is the reading, and the phone dials nothing [control:widget-session-reading]")
    func sessionSampleIsTheReading() async throws {
        let world = World()
        let (store, transport) = try await Self.connect(in: world)
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        let saved = WidgetMacStatusStore(backend: store.widgetSnapshotStore.backend)
        try saved.apply(.refused(.noPlan, atUnixSeconds: world.now), to: hostID)

        try await ClientCareTestSupport.enqueueControl(.resourceSnapshot(Self.sample(disk: 212)), on: transport)
        try await waitForClientCondition(timeout: .seconds(10), label: "the first reading") {
            saved.record(for: hostID).reading?.diskAvailableBytes == 212
        }
        #expect(saved.record(for: hostID).refusal == nil)
        #expect(saved.record(for: hostID).reading?.processorPermille == nil)

        await store.openResourceSheet()
        try await ClientCareTestSupport.enqueueControl(.resourceSnapshot(Self.sample(disk: 300)), on: transport)
        try await waitForClientCondition(timeout: .seconds(10), label: "the sample of the sheet") {
            store.latestResourceSnapshot?.diskAvailableBytes == 300
        }
        #expect(saved.record(for: hostID).reading?.diskAvailableBytes == 212)

        world.pass(seconds: WidgetMacStatusRecord.samplePauseSeconds)
        try await ClientCareTestSupport.enqueueControl(.resourceSnapshot(Self.sample(disk: 301)), on: transport)
        try await waitForClientCondition(timeout: .seconds(10), label: "the reading after a minute") {
            saved.record(for: hostID).reading?.diskAvailableBytes == 301
        }
        #expect(saved.record(for: hostID).reading?.processorPermille == 120)
        #expect(saved.record(for: hostID).reading?.readAtUnixSeconds == world.now)
        #expect(world.dials == 0)
        await store.disconnect(reason: "test complete")
    }

    @Test("A sample of the Session ends a refresh that still waits [control:widget-sample-ends-refresh]")
    func sampleEndsARunningRefresh() async throws {
        let world = World()
        let (store, transport) = try await Self.connect(in: world)
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        let saved = WidgetMacStatusStore(backend: store.widgetSnapshotStore.backend)
        let (answers, lateAnswer) = AsyncStream.makeStream(of: HostStatusAnswer.self)
        store.isProtectedDataAvailable = { true }
        store.hostStatusOverride = { _ in
            let noAnswer = world.dial()
            return await answers.first { _ in true } ?? noAnswer
        }
        try saved.apply(.reading(WidgetMacReading(Self.sample(disk: 100), readAtUnixSeconds: world.now)), to: hostID)

        let refresh = Task { await store.refreshHostStatus(hostID: hostID) }
        try await waitForClientCondition(timeout: .seconds(10), label: "the question") { world.dials == 1 }
        try await ClientCareTestSupport.enqueueControl(.resourceSnapshot(Self.sample(disk: 212)), on: transport)
        try await waitForClientCondition(timeout: .seconds(10), label: "the sample") {
            saved.record(for: hostID).reading?.diskAvailableBytes == 212
        }
        lateAnswer.yield(.noAnswer)
        await refresh.value
        #expect(saved.record(for: hostID).reading?.diskAvailableBytes == 212)
        #expect(saved.record(for: hostID).noAnswerAtUnixSeconds == nil)
        await store.disconnect(reason: "test complete")
    }

    private final class World: Sendable {
        private let seconds = Mutex<Int64>(1_800_000_000)
        private let dialCount = Mutex(0)

        var now: Int64 {
            seconds.withLock { $0 }
        }

        var dials: Int {
            dialCount.withLock { $0 }
        }

        func pass(seconds passed: Int64) {
            seconds.withLock { $0 += passed }
        }

        func dial() -> HostStatusAnswer {
            dialCount.withLock { $0 += 1 }
            return .noAnswer
        }
    }

    private static func connect(in world: World) async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = RecordingCareControlTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { world.now },
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        store.hostStatusOverride = { _ in world.dial() }
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.0.2.1:47800"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(mac)
        await store.loadPairedHosts()
        try await store.connect(to: mac, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47810))
        try await waitForClientCondition(timeout: .seconds(10), label: "the Session") {
            store.connectionState.isConnected
        }
        return (store, transport)
    }

    private static func nearbyMac(key: NoisePublicKey, port: UInt16) throws -> DiscoveredLocalHost {
        try DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(key.hexString.prefix(16)),
            port: port,
            endpoint: .hostPort(host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port)))
        )
    }

    private static func sample(disk: UInt64) throws -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 18,
            memoryAvailableBytes: 6,
            memoryTotalBytes: 24,
            diskAvailableBytes: disk,
            diskTotalBytes: 1000,
            uptimeSeconds: 7,
            battery: nil
        )
    }
}
