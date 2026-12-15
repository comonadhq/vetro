import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("Vetro App Intents and Lock Screen Privacy")
struct VetroAppIntentsTests {
    @Test("Lock Screen and Control Center hide Host and Group names [control:widget-snapshot-and-lockscreen-safety]")
    func lockScreenAndControlCenterHideHostAndGroupNames() throws {
        let secretKeyHex = "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"
        let host = WidgetHostSnapshot(
            id: WidgetHostSnapshot.stableHostID(forPublicKeyHex: secretKeyHex),
            displayName: "Secret Executive Mac",
            groupID: UUID(),
            groupName: "Confidential Boardroom",
            powerState: .awake,
            lastConnectedAtUnixSeconds: 1_796_000_000,
            updatedAtUnixSeconds: 1_796_000_100
        )

        let backend = InMemoryWidgetSnapshotBackend()
        let snapshotStore = WidgetSnapshotStore(backend: backend)
        try snapshotStore.syncWidgetSnapshots(hosts: [host], groups: [], nowUnixSeconds: 1_796_000_100)
        let encodedText = try #require(
            backend.rawData(forKey: WidgetSnapshotStore.storageKey).flatMap { String(data: $0, encoding: .utf8) }
        )
        #expect(!encodedText.lowercased().contains(secretKeyHex))
        #expect(!encodedText.contains("publicKey"))
        try snapshotStore.removeHost(id: host.id, nowUnixSeconds: 1_796_000_200)
        #expect(try snapshotStore.load().hosts.isEmpty)

        let lockText = WidgetPrivacyCopy.lockScreenText(for: host)
        let lockVoiceOver = WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: host)
        let controlText = WidgetPrivacyCopy.controlCenterText(for: host)
        let controlVoiceOver = WidgetPrivacyCopy.controlCenterAccessibilityLabel(for: host)

        for rendered in [lockText, lockVoiceOver, controlText, controlVoiceOver] {
            #expect(rendered == "Vetro")
            #expect(!rendered.contains(host.displayName))
            #expect(!rendered.contains("Confidential Boardroom"))
            #expect(!rendered.lowercased().contains(secretKeyHex))
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let hostWidgetSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroHostWidget.swift"),
            encoding: .utf8
        )
        #expect(hostWidgetSource.contains(".privacySensitive()"))
        #expect(hostWidgetSource.contains("WidgetPrivacyCopy.lockScreenText"))
        #expect(hostWidgetSource.contains("WidgetPrivacyCopy.lockScreenAccessibilityLabel"))

        let controlWidgetSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroControlCenterWidget.swift"),
            encoding: .utf8
        )
        #expect(controlWidgetSource.contains("WidgetPrivacyCopy.controlCenterText"))
        #expect(controlWidgetSource.contains("WidgetPrivacyCopy.controlCenterAccessibilityLabel"))
        #expect(controlWidgetSource.contains("LaunchVetroControlIntent"))
        #expect(controlWidgetSource.contains("resolveConfiguredHost"))
        #expect(!controlWidgetSource.contains("OpenURLIntent"))
        #expect(!controlWidgetSource.contains("host.displayName"))

        let hostWidgetConfiguredSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroHostWidget.swift"),
            encoding: .utf8
        )
        #expect(hostWidgetConfiguredSource.contains("resolveConfiguredHost"))
    }

    @Test("Entity queries read hosts and groups from WidgetSnapshotStore without Keychain")
    func entityQueriesReadFromSnapshotStore() async throws {
        let backend = InMemoryWidgetSnapshotBackend()
        let store = WidgetSnapshotStore(backend: backend)
        let groupID = UUID()
        let hostA = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Living Room Mac",
            groupID: groupID,
            groupName: "Home",
            powerState: .awake,
            lastConnectedAtUnixSeconds: 10,
            updatedAtUnixSeconds: 10
        )
        let hostB = WidgetHostSnapshot(
            id: UUID(),
            displayName: "Studio Mini",
            groupID: nil,
            groupName: nil,
            powerState: .unknown,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: 10
        )
        let group = WidgetGroupSnapshot(id: groupID, name: "Home", hostCount: 1, updatedAtUnixSeconds: 10)
        try store.syncWidgetSnapshots(hosts: [hostA, hostB], groups: [group], nowUnixSeconds: 10)

        WidgetSnapshotStoreRegistry.setOverride(store)
        defer { WidgetSnapshotStoreRegistry.setOverride(nil) }

        let hostQuery = WidgetHostEntityQuery()
        let suggestedHosts = try await hostQuery.suggestedEntities()
        #expect(suggestedHosts.map(\.id) == [hostA.id, hostB.id])

        let matchedHosts = try await hostQuery.entities(matching: "studio")
        #expect(matchedHosts.map(\.id) == [hostB.id])

        let byID = try await hostQuery.entities(for: [hostA.id])
        #expect(byID.map(\.displayName) == ["Living Room Mac"])

        let groupQuery = WidgetGroupEntityQuery()
        let suggestedGroups = try await groupQuery.suggestedEntities()
        #expect(suggestedGroups.map(\.id) == [groupID])

        let matchedGroups = try await groupQuery.entities(matching: "home")
        #expect(matchedGroups.map(\.name) == ["Home"])
    }

    @Test(
        "Locked AppIntent.perform returns promptly [control:os-surface-intent-locked-prompt-return]"
    )
    func lockedAppIntentReturnsPromptlyAndBuffersColdLaunch() async throws {
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
        _ = OSSurfaceLaunchDispatch.registerHandler(nil)
        defer {
            _ = OSSurfaceLaunchDispatch.registerHandler(nil)
            OSSurfaceLaunchDispatch.clearBufferedLaunch()
        }

        let hostID = UUID()
        let groupID = UUID()
        let entity = WidgetHostEntity(id: hostID, displayName: "Office Mac")
        _ = try await ConnectToMacIntent(mac: entity).perform()

        let prefs = InMemoryClientPreferenceBackend()
        prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        let memoryBackend = InMemoryClientKeychainBackend()
        let snapshotBackend = InMemoryWidgetSnapshotBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: memoryBackend),
            identityStore: ClientIdentityStore(backend: memoryBackend),
            groupStore: DeviceGroupStore(backend: memoryBackend),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: prefs),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: snapshotBackend),
            onReloadWidgetTimelines: {}
        )
        store.registerForOSSurfaceLaunches()
        defer { store.unregisterForOSSurfaceLaunches() }

        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))

        let groupEntity = WidgetGroupEntity(id: groupID, name: "Work")
        _ = try await ConnectToGroupIntent(group: groupEntity).perform()
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .group(groupID))

        _ = try await LaunchVetroControlIntent(mac: entity).perform()
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.source == .controlCenter)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        _ = try await LaunchVetroControlIntent(mac: nil).perform()
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
    }
}
