import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension ClientWakeOnLANTests {
    @Test("Blocked wake requests refuse cleanly with 0 broadcasts across all safety gates")
    func blockedWakeRequestsSendZeroBroadcasts() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        _ = try ClientIdentityStore(backend: keychain).loadOrCreateStaticKey()
        let lanHost = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://192.168.1.20:51234"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: ["02:11:22:33:44:55"]
        )
        _ = try await hostStore.saveHost(lanHost)

        let broadcasts = WakeCounterBox()
        let store = makeStore(
            keychain: keychain,
            snapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])] },
            sendBroadcast: { _, _, _ in broadcasts.increment() },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        store.wakeHasLocalNetworkOverride = { true }
        store.isProtectedDataAvailable = { true }
        await store.loadPairedHosts()

        store.wakeEntitlementStatusProvider = { .missing }
        #expect(await store.wakeHost(lanHost, connectWhenReady: false) == .failed(.missingEntitlement))
        #expect(store.lastErrorMessage != nil)

        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { false }
        #expect(await store.wakeHost(lanHost, connectWhenReady: false) == .failed(.notOnLocalNetwork))

        store.wakeHasLocalNetworkOverride = { true }
        _ = store.faceIDLockController.enableLock()
        store.faceIDLockController.handleSceneWillDeactivateOrBackground(isBackground: true)
        #expect(await store.wakeHost(lanHost, connectWhenReady: false) == .failed(.appLocked))

        store.faceIDLockController.handleSceneDidBecomeActive()
        _ = await store.faceIDLockController.unlockSession()
        _ = await store.faceIDLockController.disableLock()
        store.isProtectedDataAvailable = { false }
        #expect(await store.wakeHost(lanHost, connectWhenReady: false) == .failed(.keychainLocked))

        store.isProtectedDataAvailable = { true }
        store.operationState = .pairing
        #expect(await store.wakeHost(lanHost, connectWhenReady: false) == .failed(.busyPairing))
        store.operationState = .idle

        let noMACHost = PairedHostRecord(
            hostName: "Laptop Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.21:51234"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: 1001,
            wakeMACAddresses: []
        )
        _ = try await hostStore.saveHost(noMACHost)
        await store.loadPairedHosts()
        #expect(await store.wakeHost(noMACHost, connectWhenReady: false) == .failed(.missingMACAddress))
        #expect(broadcasts.value == 0)
        #expect(store.pendingWakeAttempt == nil)
    }

    @Test("Wake Mac broadcasts magic packet, updates widget snapshot to awake, and connects over LAN")
    func wakeMacBroadcastsUpdatesWidgetAndConnects() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        _ = try ClientIdentityStore(backend: keychain).loadOrCreateStaticKey()
        let mac = try MACAddress(parsing: "02:11:22:33:44:55")
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://10.0.0.7:51234", lanRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: [mac.canonicalString]
        )
        _ = try await hostStore.saveHost(host)

        let snapshotBackend = InMemoryWidgetSnapshotBackend()
        let snapshotStore = WidgetSnapshotStore(backend: snapshotBackend)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostKey.hexString)
        try seedAsleepSnapshot(hostID: hostID, snapshotStore: snapshotStore)

        let broadcasts = WakePacketBox()
        let store = makeStore(
            keychain: keychain,
            snapshotStore: snapshotStore,
            clock: { 2500 },
            transportFactory: { _ in ScriptedHostUpdateTransport() }
        )
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { true }
        store.isProtectedDataAvailable = { true }
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])] },
            sendBroadcast: { packet, _, _ in broadcasts.append(packet) },
            hostAddressResolver: { [$0] },
            probeHost: { host, _, _, _ throws(NetworkAdapterError) in
                guard host == "192.168.1.20" else {
                    throw .requestTimedOut
                }
            },
            sleep: { _ in }
        )
        await store.loadPairedHosts()

        let result = await store.wakeHost(host, connectWhenReady: true)
        let expected = OSSurfaceWakeExecutionResult.ready(
            HostPowerUpdate(hostID: hostID, hostName: "Studio Mac", powerState: .awake),
            route: lanRoute
        )
        #expect(result == expected)
        #expect(broadcasts.packets == [WakeOnLANPacket.buildMagicPacket(for: mac)])
        #expect(store.pendingWakeAttempt == nil)
        #expect(store.activeTransportRoute == lanRoute)

        let updated = try snapshotStore.load().hosts.first(where: { $0.id == hostID })
        #expect(updated?.powerState == .awake)
        #expect(updated?.powerStateUpdatedAtUnixSeconds == 2500)
        let snapshotText = String(
            data: snapshotBackend.rawData(forKey: WidgetSnapshotStore.storageKey) ?? Data(),
            encoding: .utf8
        ) ?? ""
        #expect(!snapshotText.contains(mac.canonicalString))
    }

    @Test("Wake timeout preserves asleep snapshot and WakeHostIntent wakes without opening a Session")
    func wakeTimeoutCancellationAndSiriIntent() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        _ = try ClientIdentityStore(backend: keychain).loadOrCreateStaticKey()
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: [lanRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: ["02:11:22:33:44:55"]
        )
        _ = try await hostStore.saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostKey.hexString)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        try seedAsleepSnapshot(hostID: hostID, snapshotStore: snapshotStore)

        let store = makeStore(keychain: keychain, snapshotStore: snapshotStore, clock: { 3000 })
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { true }
        store.isProtectedDataAvailable = { true }
        store.wakeTimeoutSeconds = 0.2
        let boundTarget = WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [boundTarget] },
            sendBroadcast: { _, _, _ in },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut },
            sleep: { _ in },
            maxProbeAttempts: 2
        )
        await store.loadPairedHosts()

        #expect(await store.wakeHost(host, connectWhenReady: false) == .failed(.timedOut))
        #expect(store.pendingWakeAttempt == nil)
        #expect(try snapshotStore.load().hosts.first(where: { $0.id == hostID })?.powerState == .asleep)

        let readyBroadcasts = WakeCounterBox()
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [boundTarget] },
            sendBroadcast: { _, _, _ in readyBroadcasts.increment() },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        store.registerForOSSurfaceLaunches()
        defer { store.unregisterForOSSurfaceLaunches() }

        _ = try await WakeHostIntent(host: WidgetHostEntity(id: hostID, displayName: "Studio Mac")).perform()
        #expect(readyBroadcasts.value == 1)
        #expect(!store.connectionState.isConnected)
        #expect(try snapshotStore.load().hosts.first(where: { $0.id == hostID })?.powerState == .awake)
    }

    @Test("OSSurfaceWakeCoordinator satisfies Kleisli composition and error short-circuit laws")
    func wakeCoordinatorKleisliLaws() async {
        let hostKey = NoisePrivateKey().publicKey
        let clientKey = NoisePrivateKey()
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: [lanRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: ["02:aa:bb:cc:dd:ee"]
        )
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostKey.hexString)

        let okEffects = WakeEffectLog()
        let okCoordinator = makeLawCoordinator(
            host: host,
            clientKey: clientKey,
            effects: okEffects,
            wakeOutcome: .success(WakeOnLANReady(route: lanRoute, broadcastsSent: 1, probeAttempts: 1))
        )
        let expected = OSSurfaceWakeExecutionResult.ready(
            HostPowerUpdate(hostID: hostID, hostName: "Studio Mac", powerState: .awake),
            route: lanRoute
        )
        #expect(await okCoordinator.runWakeIntent(hostID: hostID) == expected)
        #expect(okEffects.entries == [
            "loadHosts",
            "askPlan",
            "loadIdentity",
            "wakeHost",
            "loadHosts",
            "snapshot:awake"
        ])

        let failEffects = WakeEffectLog()
        let failCoordinator = makeLawCoordinator(
            host: host,
            clientKey: clientKey,
            effects: failEffects,
            wakeOutcome: .failure(.timedOut)
        )
        #expect(await failCoordinator.runWakeIntent(hostID: hostID) == .failed(.timedOut))
        #expect(failEffects.entries == ["loadHosts", "askPlan", "loadIdentity", "wakeHost"])
    }

    @Test("Removing a Host during wake cancels the attempt and opens 0 sessions")
    func removingHostDuringWakeCancelsAndNeverConnects() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        _ = try ClientIdentityStore(backend: keychain).loadOrCreateStaticKey()
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: [lanRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: ["02:11:22:33:44:55"]
        )
        _ = try await hostStore.saveHost(host)

        let probeEntered = WakeAsyncGate()
        let allowProbeFinish = WakeAsyncGate()
        let connectCalls = WakeCounterBox()
        let store = makeStore(
            keychain: keychain,
            snapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            transportFactory: { _ in
                connectCalls.increment()
                return ScriptedHostUpdateTransport()
            }
        )
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { true }
        store.isProtectedDataAvailable = { true }
        let boundTarget = WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [boundTarget] },
            sendBroadcast: { _, _, _ in },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ in
                await probeEntered.signal()
                await allowProbeFinish.wait()
            },
            sleep: { _ in }
        )
        await store.loadPairedHosts()

        let wakeTask = Task { @MainActor in
            await store.wakeHost(host, connectWhenReady: true)
        }
        await probeEntered.wait()
        await store.removeHost(host)
        await allowProbeFinish.signal()

        let result = await wakeTask.value
        #expect(result == .failed(.cancelled) || result == .failed(.hostNotFound))
        #expect(connectCalls.value == 0)
        #expect(!store.connectionState.isConnected)
        #expect(store.activeTransportRoute == nil)
        #expect(store.pendingWakeAttempt == nil)
    }

    @Test("WorkspaceStore wake stops before burst 2 when local network drops mid-attempt")
    func workspaceStoreWakeStopsBeforeBurst2OnLocalNetworkDrop() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        _ = try ClientIdentityStore(backend: keychain).loadOrCreateStaticKey()
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: [lanRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 1000,
            wakeMACAddresses: ["02:11:22:33:44:55"]
        )
        _ = try await hostStore.saveHost(host)

        let broadcasts = WakeCounterBox()
        let store = makeStore(
            keychain: keychain,
            snapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        var hasLAN = true
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { hasLAN }
        store.isProtectedDataAvailable = { true }
        let boundTarget = WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [boundTarget] },
            sendBroadcast: { _, _, _ in broadcasts.increment() },
            hostAddressResolver: { _ in ["192.168.1.20"] },
            probeHost: { _, _, _, _ throws(NetworkAdapterError) in
                await MainActor.run { hasLAN = false }
                throw .requestTimedOut
            },
            sleep: { _ in },
            maxProbeAttempts: 3
        )
        await store.loadPairedHosts()

        let result = await store.wakeHost(host, connectWhenReady: false)
        #expect(result == .failed(.notOnLocalNetwork))
        #expect(broadcasts.value == 1)
    }

    private func makeLawCoordinator(
        host: PairedHostRecord,
        clientKey: NoisePrivateKey,
        effects: WakeEffectLog,
        wakeOutcome: Result<WakeOnLANReady, WakeOnLANError>
    ) -> OSSurfaceWakeCoordinator {
        OSSurfaceWakeCoordinator(
            authorizationState: {
                PowerAuthorizationState(isAppLocked: false, lockGeneration: 1, isProtectedDataAvailable: true)
            },
            isPairing: { false },
            loadHosts: {
                effects.append("loadHosts")
                return [host]
            },
            hasPlan: {
                effects.append("askPlan")
                return true
            },
            loadIdentityKey: {
                effects.append("loadIdentity")
                return clientKey
            },
            entitlementStatus: { .granted },
            hasLocalNetwork: { true },
            wakeHost: { _, _ in
                effects.append("wakeHost")
                return wakeOutcome
            },
            updatePowerStateSnapshot: { _, state, _ in
                effects.append("snapshot:\(state.rawValue)")
            },
            clock: { 4000 },
            timeoutSeconds: 5.0,
            onHostMissing: {}
        )
    }
}
