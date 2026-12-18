import AppIntents
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("OS Surface Power Intents and Widget Staleness")
struct VetroPowerIntentsTests {
    @Test(
        "Power intents run over short Noise with 0 frames [control:os-surface-power-intents]"
    )
    func powerIntentsRequireAuthAndRunShortNoiseWithoutSession() async throws {
        #expect(LockHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(SleepHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(WakeHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(RunHostPowerControlIntent.authenticationPolicy == .requiresAuthentication)
        #expect(LockHostIntent.supportedModes == .background)
        #expect(SleepHostIntent.supportedModes == .background)
        #expect(WakeHostIntent.supportedModes == .background)

        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        let receivedActions = Mutex<[PowerActionKind]>([])
        await arbiter.setPowerActionHandler { request in
            receivedActions.withLock { $0.append(request.action) }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let now = Mutex<Int64>(1_800_000_000)
        let reloadCount = Mutex(0)
        let fixture = try await makeStoreFixture(
            hostName: "Studio Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://127.0.0.1:\(port)"],
            clock: { now.withLock { $0 } },
            onReload: { reloadCount.withLock { $0 += 1 } }
        )
        defer { fixture.tearDown() }

        let entity = WidgetHostEntity(id: fixture.hostID, displayName: "Studio Host")
        _ = try await LockHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock])
        #expect(fixture.store.connectionState == .disconnected)
        #expect(await arbiter.activeSessionID == nil)
        let lockedSnap = try #require(try fixture.snapshotStore.load().host(withID: fixture.hostID))
        #expect(lockedSnap.powerState == .locked)
        #expect(lockedSnap.powerStateUpdatedAtUnixSeconds == 1_800_000_000)

        now.withLock { $0 = 1_800_000_050 }
        _ = try await SleepHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock, .sleep])
        #expect(fixture.store.connectionState == .disconnected)
        let asleepSnap = try #require(try fixture.snapshotStore.load().host(withID: fixture.hostID))
        #expect(asleepSnap.powerState == .asleep)
        #expect(asleepSnap.powerStateUpdatedAtUnixSeconds == 1_800_000_050)
        #expect(reloadCount.withLock { $0 } >= 2)

        _ = try await WakeHostIntent(host: entity).perform()
        #expect(receivedActions.withLock { $0 } == [.lock, .sleep])
        try await Self.assertLeftIdentityAndAssociativityLaws()
    }

    @Test(
        "Face ID lock, locked Keychain, and view-only pairing run 0 Host power calls"
    )
    func lockedAppLockedKeychainAndViewOnlyRunZeroHostCalls() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let networkCalls = Mutex(0)

        let lockedFixture = try await makeStoreFixture(
            hostName: "Locked Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.20:51000"],
            enableFaceIDLock: true
        )
        lockedFixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let lockedRes = await lockedFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: lockedFixture.hostID, action: .lock, source: .appIntent)
        )
        #expect(lockedRes == .failed(.appLocked))
        #expect(networkCalls.withLock { $0 } == 0)

        let controlRes = await lockedFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: lockedFixture.hostID, action: .sleep, source: .controlCenter)
        )
        #expect(controlRes == .deferred)
        #expect(lockedFixture.store.pendingControlCenterPowerRequest?.hostID == lockedFixture.hostID)
        #expect(networkCalls.withLock { $0 } == 0)
        lockedFixture.store.reconcileSurfaceLaunchLifecycle(didEnterBackground: true)
        #expect(lockedFixture.store.pendingControlCenterPowerRequest == nil)
        lockedFixture.tearDown()

        let lockedKeychainBackend = LockedReadClientKeychainBackend()
        let keychainStore = WorkspaceStore(
            hostStore: PairedHostStore(backend: lockedKeychainBackend),
            identityStore: ClientIdentityStore(backend: lockedKeychainBackend),
            groupStore: DeviceGroupStore(backend: lockedKeychainBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        keychainStore.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let kcOutcome = await keychainStore.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: UUID(), action: .lock, source: .appIntent)
        )
        #expect(kcOutcome == .failed(.keychainLocked))
        #expect(networkCalls.withLock { $0 } == 0)

        let extraHostFixture = try await makeFreeTierTwoHostFixture(clientStaticKey: clientKey)
        extraHostFixture.store.shortPowerQUICSenderOverride = { request, _, _ throws(NetworkAdapterError) in
            networkCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let viewOnlyOutcome = await extraHostFixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: extraHostFixture.extraHostID, action: .lock, source: .appIntent)
        )
        #expect(viewOnlyOutcome == .failed(.viewOnlyPairing))
        #expect(networkCalls.withLock { $0 } == 0)
        extraHostFixture.tearDown()
    }

    @Test(
        "Widget power state marks stale at 5m and preserves prior snapshot [control:widget-power-staleness]"
    )
    func widgetPowerStateStalenessTimelineAndAtomicFallback() async throws {
        let secretKeyHex = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: secretKeyHex)
        let recordedAt: Int64 = 1_800_000_000
        let initialHost = WidgetHostSnapshot(
            id: hostID,
            displayName: "Boardroom Studio",
            groupID: nil,
            groupName: nil,
            powerState: .awake,
            lastConnectedAtUnixSeconds: recordedAt,
            updatedAtUnixSeconds: recordedAt,
            powerStateUpdatedAtUnixSeconds: recordedAt
        )
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        try store.syncWidgetSnapshots(hosts: [initialHost], groups: [], nowUnixSeconds: recordedAt)

        backend.setNextWriteError(.writeFailed("Simulated disk error"))
        #expect(throws: WidgetSnapshotError.writeFailed("Simulated disk error")) {
            try store.updatePowerStateSnapshot(
                hostID: hostID,
                powerState: .locked,
                nowUnixSeconds: recordedAt + 20
            )
        }
        let preserved = try #require(try store.load().host(withID: hostID))
        #expect(preserved.powerState == .awake)
        #expect(preserved.powerStateUpdatedAtUnixSeconds == recordedAt)

        try store.updatePowerStateSnapshot(hostID: hostID, powerState: .locked, nowUnixSeconds: recordedAt + 20)
        let rawJSON = try #require(
            backend.rawData(forKey: WidgetSnapshotStore.storageKey).flatMap { String(data: $0, encoding: .utf8) }
        )
        #expect(!rawJSON.lowercased().contains(secretKeyHex))
        #expect(!rawJSON.contains("publicKey"))

        let updated = try #require(try store.load().host(withID: hostID))
        #expect(updated.powerState == .locked)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 299) == false)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 300) == true)

        let freshDate = Date(timeIntervalSince1970: TimeInterval(recordedAt + 120))
        let specs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: freshDate
        )
        #expect(specs.count == 2)
        #expect(specs[0].date == freshDate)
        #expect(specs[1].date == Date(timeIntervalSince1970: TimeInterval(recordedAt + 20 + 300)))
        #expect(WidgetPowerStatusCopy.homeScreenBadge(for: updated, at: specs[0].date) == "Locked")
        #expect(WidgetPowerStatusCopy.homeScreenBadge(for: updated, at: specs[1].date) == "Locked · Stale")

        let alreadyStaleDate = Date(timeIntervalSince1970: TimeInterval(recordedAt + 600))
        let staleSpecs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: alreadyStaleDate
        )
        #expect(staleSpecs.count == 1)

        #expect(WidgetPrivacyCopy.lockScreenText(for: updated) == "Vetro")
        #expect(WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: updated) == "Vetro")
        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .lock) == "Lock Host")
        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .sleep) == "Sleep Host")
        try await Self.assertRightIdentityLaws()
    }

    @Test("Coordinator composes sendPowerAction and snapshot update")
    func coordinatorComposesSendPowerActionAndSnapshotUpdate() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.40:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: record.publicKeyHex)
        let snapshotStore = try makeAwakeSnapshotStore(hostID: hostID, hostName: record.hostName)
        let coordinator = makeRefusingPowerCoordinator(
            record: record,
            clientKey: clientKey,
            snapshotStore: snapshotStore
        )
        let refused = await coordinator.runPowerIntent(hostID: hostID, action: .lock, source: .appIntent)
        #expect(refused == .failed(.hostViewOnly))
        #expect(try snapshotStore.load().host(withID: hostID)?.powerState == .awake)
    }

    @Test("Uncertain short Sleep reply keeps active Session failover suppression intact")
    func uncertainSleepReplyKeepsFailoverSuppressionIntact() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let fixture = try await makeStoreFixture(
            hostName: "Studio Host",
            hostPublicKey: hostKey.publicKey,
            clientStaticKey: clientKey,
            endpoints: ["lan://192.168.1.40:51000"]
        )
        defer { fixture.tearDown() }

        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 720, scaleFactor: 2)
        fixture.store.activeConnectedHostPublicKeyHex = hostKey.publicKey.hexString
        fixture.store.connectionState = .connected(
            hostName: "Studio Host",
            displays: [display],
            hostInputEnabled: true
        )
        let sessionToken = fixture.store.activeSessionToken
        fixture.store.shortPowerQUICSenderOverride = { _, _, _ throws(NetworkAdapterError) in
            throw .powerActionReplyUncertain("reply lost")
        }

        let result = await fixture.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: fixture.hostID, action: .sleep, source: .appIntent)
        )
        #expect(result == .failed(.replyUncertain))
        #expect(fixture.store.productivity.suppressAutoFailoverForSleepToken == sessionToken)
    }
}
