import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("OS Surface Launch Coordinator")
struct OSSurfaceLaunchCoordinatorTests {
    func makeHost(
        name: String,
        keyByte: String,
        groupID: String? = nil,
        endpoints: [String] = ["lan://192.168.1.10:47800"]
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: keyByte, count: 64),
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_796_000_000,
            lastConnectedAtUnixSeconds: nil,
            groupID: groupID
        )
    }

    func makeHarness(
        lockEnabled: Bool = false,
        tier: EntitlementMode = .selfBuilt,
        pauseDial: Bool = false,
        initialSceneActive: Bool = true,
        keychain: SwitchableKeychainBackend = SwitchableKeychainBackend(),
        clock: InterruptionClock? = nil
    ) -> SurfaceLaunchTestHarness {
        let snapshotBackend = InMemoryWidgetSnapshotBackend()
        let biometrics = ControlledBiometricPort()
        let prefs = InMemoryClientPreferenceBackend()
        if lockEnabled {
            prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        }
        let lockController = FaceIDLockController(
            authPort: biometrics,
            preferences: prefs,
            initialSceneState: initialSceneActive ? .active : .inactive,
            now: { clock?.now ?? .now }
        )
        let recorder = SurfaceLaunchRecorder()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: tier,
                billingClient: CountingStoreKitClient()
            ),
            faceIDLockController: lockController,
            enableBonjour: false,
            transportFactory: { _ in
                let transport = ControllableLaunchTransport(pauseDial: pauseDial) { keyHex in
                    recorder.dialedHostKeys.withLock { $0.append(keyHex) }
                }
                recorder.lastTransport.withLock { $0 = transport }
                return transport
            },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: snapshotBackend),
            onReloadWidgetTimelines: {
                recorder.reloadCount.withLock { $0 += 1 }
            },
            initialSceneActive: initialSceneActive
        )
        return SurfaceLaunchTestHarness(
            store: store,
            snapshotBackend: snapshotBackend,
            biometrics: biometrics,
            recorder: recorder
        )
    }

    @Test(
        "Cold launch awaits hydration and reconciles corrupt snapshots [control:os-surface-cold-launch-hydration]"
    )
    func coldLaunchAwaitsHydrationAndReconcilesCorruptSnapshot() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Studio Mac", keyByte: "a")
        try await PairedHostStore(backend: keychain).saveHost(host)

        let harness = makeHarness(keychain: keychain)
        harness.snapshotBackend.setRawData(Data("corrupt-json".utf8), forKey: WidgetSnapshotStore.storageKey)

        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        let initialOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        if case .deferred = initialOutcome {
            #expect(true)
        } else {
            Issue.record("Expected deferred outcome before hydration, got \(initialOutcome)")
        }
        #expect(harness.dialedHostKeys.isEmpty)

        await harness.store.startDiscoveryAndLoad()
        await harness.store.surfaceLaunchDrainTask?.value

        #expect(harness.dialedHostKeys == [host.publicKeyHex])
        #expect(harness.reloadCount >= 1)
        let synced = try harness.store.widgetSnapshotStore.load()
        #expect(synced.hosts.map(\.id) == [hostID])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test("Locked Keychain read failure dials zero routes and reports error [control:os-surface-locked-keychain]")
    func lockedKeychainDialsZeroRoutes() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Locked Mac", keyByte: "b")
        try await PairedHostStore(backend: keychain).saveHost(host)

        let harness = makeHarness(keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        keychain.setReadError(.readFailed("Device Keychain is locked"))
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        let outcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))

        #expect(outcome == .keychainLocked)
        #expect(harness.dialedHostKeys.isEmpty)
        #expect(harness.store.lastErrorMessage != nil)
    }

    @Test(
        "Locked launch defers across Face ID prompt until active unlock [control:os-surface-faceid-gating]"
    )
    func lockedLaunchDefersUntilActiveUnlock() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Private Mac", keyByte: "c")
        try await PairedHostStore(backend: keychain).saveHost(host)

        let harness = makeHarness(lockEnabled: true, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
        let outcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        if case .deferred = outcome {
            #expect(true)
        } else {
            Issue.record("Expected deferred launch while locked, got \(outcome)")
        }
        #expect(harness.dialedHostKeys.isEmpty)
        #expect(harness.store.faceIDLockController.shouldBlockVideoFrames)

        await harness.biometrics.configure(outcome: .authenticated, pause: true)
        let unlockTask = Task { await harness.store.unlockWithFaceID() }
        await harness.biometrics.waitUntilAuthStarted()

        await harness.store.handleScenePhaseChange(.inactive)
        await harness.biometrics.resolve(with: .authenticated)
        let unlockedWhileInactive = await unlockTask.value
        #expect(!unlockedWhileInactive)
        #expect(harness.store.faceIDLockController.shouldBlockVideoFrames)
        #expect(harness.dialedHostKeys.isEmpty)

        await harness.store.handleScenePhaseChange(.active)
        await harness.store.surfaceLaunchDrainTask?.value

        #expect(!harness.store.faceIDLockController.shouldBlockVideoFrames)
        #expect(harness.dialedHostKeys == [host.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test(
        "Background and Face ID cancel clear pending launches and abort dials [control:os-surface-background-cancel]"
    )
    func backgroundAndCancelClearPendingAndAbortActiveDial() async throws {
        let keychain = SwitchableKeychainBackend()
        let host = makeHost(name: "Mac One", keyByte: "d")
        try await PairedHostStore(backend: keychain).saveHost(host)
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)

        let lockedHarness = makeHarness(lockEnabled: true, keychain: keychain)
        await lockedHarness.store.startDiscoveryAndLoad()
        _ = await lockedHarness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        #expect(lockedHarness.store.surfaceLaunchCoordinator.pendingRequest != nil)

        await lockedHarness.store.handleScenePhaseChange(.background)
        #expect(lockedHarness.store.surfaceLaunchCoordinator.pendingRequest == nil)
        #expect(lockedHarness.store.surfaceLaunchCoordinator.lastOutcome == .cancelled)

        await lockedHarness.store.handleScenePhaseChange(.active)
        _ = await lockedHarness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        await lockedHarness.biometrics.configure(outcome: .cancelled, pause: false)
        let unlocked = await lockedHarness.store.unlockWithFaceID()
        #expect(!unlocked)
        #expect(lockedHarness.store.surfaceLaunchCoordinator.pendingRequest == nil)
        #expect(lockedHarness.store.surfaceLaunchCoordinator.lastOutcome == .cancelled)

        let dialHarness = makeHarness(lockEnabled: false, pauseDial: true, keychain: keychain)
        await dialHarness.store.startDiscoveryAndLoad()
        let launchTask = Task {
            await dialHarness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        }
        while dialHarness.lastTransport == nil {
            await Task.yield()
        }
        let transport = try #require(dialHarness.lastTransport)
        await transport.waitUntilDialStarted()
        #expect(dialHarness.store.activeConnectToken != nil)

        await dialHarness.store.handleScenePhaseChange(.background)
        let dialOutcome = await launchTask.value
        #expect(dialOutcome == .cancelled || dialHarness.store.surfaceLaunchCoordinator.lastOutcome == .cancelled)
        #expect(dialHarness.store.activeConnectToken == nil)
    }

    @Test(
        "Same-Host launch keeps Session, dismisses sheets, refuses pairing [control:os-surface-same-host-and-pairing]"
    )
    func sameHostPreservedSheetsDismissedAndPairingRefused() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "Mac A", keyByte: "1")
        let hostB = makeHost(name: "Mac B", keyByte: "2")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)

        let harness = makeHarness(keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)
        harness.store.activeConnectedHostPublicKeyHex = hostA.publicKeyHex
        harness.store.connectionState = .connected(hostName: hostA.hostName, displays: [], hostInputEnabled: true)

        let epochBefore = harness.store.surfaceLaunchSheetDismissal.epoch
        let sameOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idA)))
        #expect(sameOutcome == .alreadyConnected(hostID: idA))
        #expect(harness.dialedHostKeys.isEmpty)
        #expect(harness.store.surfaceLaunchSheetDismissal.epoch == epochBefore + 1)
        #expect(!harness.store.surfaceLaunchSheetDismissal.keepsPlanPage)

        harness.store.operationState = .pairing
        let pairingOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idB)))
        #expect(pairingOutcome == .refusedWhilePairing)
        #expect(harness.dialedHostKeys.isEmpty)

        harness.store.operationState = .idle
        let switchOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(idB)))
        #expect(switchOutcome == .startedConnect(hostID: idB))
        #expect(harness.dialedHostKeys == [hostB.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }

    @Test(
        "Live Keychain enforces removed Host and group filter with no plan [control:os-surface-live-keychain-and-tier]"
    )
    func liveKeychainGroupLobbyFilterAndTierLimits() async throws {
        let keychain = SwitchableKeychainBackend()
        let groupStore = DeviceGroupStore(backend: keychain)
        let workGroup = try await groupStore.createGroup(name: "Work", nowUnixSeconds: 100)
        let emptyGroup = try await groupStore.createGroup(name: "Empty", nowUnixSeconds: 101)
        let workUUID = try #require(UUID(uuidString: workGroup.id))
        let emptyUUID = try #require(UUID(uuidString: emptyGroup.id))

        let hostA = makeHost(name: "Work A", keyByte: "3", groupID: workGroup.id)
        let hostB = makeHost(name: "Work B", keyByte: "4", groupID: workGroup.id)
        let other = makeHost(name: "Other Mac", keyByte: "a", groupID: nil)
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        try await hostStore.saveHost(other)

        let harness = makeHarness(tier: .selfBuilt, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let missingID = UUID()
        let missingOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(missingID)))
        #expect(missingOutcome == .hostNotFound(missingID))
        #expect(harness.dialedHostKeys.isEmpty)

        let emptyOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .group(emptyUUID)))
        #expect(emptyOutcome == .groupEmpty(emptyUUID))
        #expect(harness.dialedHostKeys.isEmpty)

        harness.store.firstScreen.chosenMac = other.publicKeyHex
        let multiOutcome = await harness.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .group(workUUID)))
        #expect(multiOutcome == .filteredLobbyToGroup(groupID: workUUID, matchingHostCount: 2))
        #expect(harness.store.selectedGroupID == workGroup.id)
        #expect(harness.store.shownMac?.groupID == workGroup.id)
        #expect(harness.dialedHostKeys.isEmpty)

        let noPlan = makeHarness(tier: .storeKitManaged, keychain: keychain)
        await noPlan.store.startDiscoveryAndLoad()
        let groupOutcome = await noPlan.store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .group(workUUID)))
        #expect(groupOutcome == .filteredLobbyToGroup(groupID: workUUID, matchingHostCount: 2))
        #expect(!noPlan.store.isPlanPagePresented)
        #expect(noPlan.dialedHostKeys.isEmpty)
    }

    @Test(
        "Single monotonic slot deduplicates and applies latest-wins [control:os-surface-monotonic-latest-wins]"
    )
    func monotonicSlotDeduplicatesAndAppliesLatestWins() async throws {
        let keychain = SwitchableKeychainBackend()
        let hostA = makeHost(name: "First Mac", keyByte: "5")
        let hostB = makeHost(name: "Second Mac", keyByte: "6")
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        let idA = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex)
        let idB = WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)

        let harness = makeHarness(lockEnabled: true, keychain: keychain)
        await harness.store.startDiscoveryAndLoad()

        let first = harness.store.submitSurfaceLaunchNonBlocking(target: .host(idA), source: .appIntent)
        let duplicate = harness.store.submitSurfaceLaunchNonBlocking(target: .host(idA), source: .appIntent)
        let replacement = harness.store.submitSurfaceLaunchNonBlocking(target: .host(idB), source: .widgetURL)

        guard case let .deferredUntilReady(req1) = first,
              case let .deduplicated(dupReq) = duplicate,
              case let .deferredUntilReady(req2) = replacement
        else {
            Issue.record("Unexpected queue decisions: \(first), \(duplicate), \(replacement)")
            return
        }
        #expect(dupReq == req1)
        #expect(req2.sequence > req1.sequence)
        #expect(harness.store.surfaceLaunchCoordinator.pendingRequest == req2)

        await harness.biometrics.configure(outcome: .authenticated, pause: false)
        let unlocked = await harness.store.unlockWithFaceID()
        #expect(unlocked)
        await harness.store.surfaceLaunchDrainTask?.value

        #expect(harness.dialedHostKeys == [hostB.publicKeyHex])
        await harness.store.disconnect(reason: "test cleanup")
    }
}
