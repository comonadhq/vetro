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
@Suite("OS Surface Power Intents and Widget Staleness", .timeLimit(.minutes(1)))
struct VetroPowerIntentsTests {
    @Test(
        "Power intents run over short Noise with 0 frames [control:os-surface-power-intents]"
    )
    func powerIntentsRequireAuthAndRunShortNoiseWithoutSession() async throws {
        #expect(LockHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(SleepHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(RunHostPowerControlIntent.authenticationPolicy == .requiresAuthentication)
        #expect(LockHostIntent.supportedModes == .background)
        #expect(SleepHostIntent.supportedModes == .background)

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
        #expect(fixture.store.firstScreen.facts[hostKey.publicKey.hexString]?.condition == .asleep)
        #expect(asleepSnap.powerStateUpdatedAtUnixSeconds == 1_800_000_050)
        #expect(reloadCount.withLock { $0 } >= 2)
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
    }

    @Test(
        "Widget power state shows its time after 5m and preserves prior snapshot [control:widget-power-staleness]"
    )
    func widgetPowerStateStalenessTimelineAndAtomicFallback() throws {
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
        let recorded = Date(timeIntervalSince1970: TimeInterval(preserved.powerStateUpdatedAtUnixSeconds ?? 0))
        #expect(WidgetPowerStatusCopy.homeScreenBadge(for: preserved, at: recorded) == "Ready")
        #expect(preserved.powerStateUpdatedAtUnixSeconds == recordedAt)

        try store.updatePowerStateSnapshot(hostID: hostID, powerState: .locked, nowUnixSeconds: recordedAt + 20)
        let updated = try #require(try store.load().host(withID: hostID))
        #expect(updated.powerState == .locked)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 299) == false)
        #expect(updated.isPowerStateStale(atUnixSeconds: recordedAt + 20 + 300) == true)

        let calendar = try Self.utcCalendar()
        let specs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: Date(timeIntervalSince1970: TimeInterval(recordedAt + 120)),
            calendar: calendar
        )
        #expect(specs.map { Int64($0.date.timeIntervalSince1970) - recordedAt } == [120, 320, 57600])
        let badges = specs.compactMap {
            WidgetPowerStatusCopy.homeScreenBadge(for: updated, at: $0.date, calendar: calendar)
        }
        #expect(badges.first == "Locked")
        #expect(badges.count == 3 && Set(badges).count == 3)

        let staleSpecs = try WidgetHostTimelineBuilder.makeEntries(
            payload: store.load(),
            selectedID: hostID,
            now: Date(timeIntervalSince1970: TimeInterval(recordedAt + 600)),
            calendar: calendar
        )
        #expect(staleSpecs.map { Int64($0.date.timeIntervalSince1970) - recordedAt } == [600, 57600])

        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .lock) == "Lock Computer")
        #expect(WidgetPrivacyCopy.controlCenterPowerText(for: .sleep) == "Sleep Computer")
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

extension VetroPowerIntentsTests {
    struct PowerBadgeSample: Sendable {
        let state: WidgetHostPowerState
        let age: Int64
        let start: String?
        var end = ""
    }

    @Test("A state shows its time after 5 minutes, and later also its date [control:widget-power-time]", arguments: [
        PowerBadgeSample(state: .awake, age: 299, start: "Ready"),
        PowerBadgeSample(state: .awake, age: 300, start: "Ready · ", end: "8:00"),
        PowerBadgeSample(state: .awake, age: 57599, start: "Ready · ", end: "8:00"),
        PowerBadgeSample(state: .awake, age: 57600, start: "Ready · 15 Jan", end: "8:00"),
        PowerBadgeSample(state: .locked, age: 299, start: "Locked"),
        PowerBadgeSample(state: .locked, age: 300, start: "Locked · ", end: "8:00"),
        PowerBadgeSample(state: .locked, age: 86400, start: "Locked · 15 Jan", end: "8:00"),
        PowerBadgeSample(state: .asleep, age: 299, start: "Asleep"),
        PowerBadgeSample(state: .asleep, age: 300, start: "Asleep · ", end: "8:00"),
        PowerBadgeSample(state: .asleep, age: 86400, start: "Asleep · 15 Jan", end: "8:00"),
        PowerBadgeSample(state: .unknown, age: 299, start: nil),
        PowerBadgeSample(state: .unknown, age: 86400, start: nil)
    ])
    func powerBadge(sample: PowerBadgeSample) throws {
        let recordedAt: Int64 = 1_800_000_000
        let badge = try WidgetPowerStatusCopy.homeScreenBadge(
            for: Self.widgetHost(sample.state, at: recordedAt),
            at: Date(timeIntervalSince1970: TimeInterval(recordedAt + sample.age)),
            locale: Locale(identifier: "en_GB"),
            calendar: Self.utcCalendar()
        )
        guard let start = sample.start else {
            #expect(badge == nil)
            return
        }
        let text = try #require(badge)
        #expect(text.hasPrefix(start) && text.hasSuffix(sample.end))
        #expect((text == start) == sample.end.isEmpty)
        #expect(text.contains("Jan") == start.contains("Jan"))
        #expect(!text.contains("Stale") && !text.contains("Awake"))
    }

    @Test("The Connect widget changes at midnight only when a Mac has a state [control:widget-power-midnight]")
    func midnightEntry() throws {
        let calendar = try Self.utcCalendar()
        func ages(_ state: WidgetHostPowerState) -> [Int64] {
            WidgetHostTimelineBuilder.makeEntries(
                payload: WidgetSnapshotPayload(
                    hosts: [Self.widgetHost(state, at: 1_800_000_000)],
                    groups: [],
                    updatedAtUnixSeconds: 1_800_000_000
                ),
                selectedID: nil,
                now: Date(timeIntervalSince1970: 1_800_057_500),
                calendar: calendar
            ).map { Int64($0.date.timeIntervalSince1970) - 1_800_000_000 }
        }
        #expect(ages(.asleep) == [57500, 57600])
        #expect(ages(.unknown) == [57500])
    }

    @Test("The Connect widget and its control show the symbol of the Mac [control:widget-own-symbol]", arguments: [
        "VetroHostWidget", "VetroControlCenterWidget"
    ])
    func ownSymbol(file: String) throws {
        let apps = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: apps.appending(path: "ClientApple/Widgets/\(file).swift"),
            encoding: .utf8
        )
        #expect(!source.contains("desktopcomputer"))
        #expect(source.contains("(host?.kind ?? .desktop).systemImage"))
    }

    private static func utcCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        return calendar
    }

    private static func widgetHost(_ state: WidgetHostPowerState, at seconds: Int64) -> WidgetHostSnapshot {
        WidgetHostSnapshot(
            id: UUID(),
            displayName: "Studio Mac",
            groupID: nil,
            groupName: nil,
            powerState: state,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: seconds
        )
    }
}
