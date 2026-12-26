import AppIntents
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
        try Self.assertWidgetSourcesHidePrivateNames(repoRoot: repoRoot)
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

    @Test("Each action that opens a Mac asks for an unlocked device [control:launch-needs-unlock]")
    func launchActionsNeedAnUnlockedDevice() {
        #expect(ConnectToHostIntent.authenticationPolicy == .requiresAuthentication)
        #expect(ConnectToGroupIntent.authenticationPolicy == .requiresAuthentication)
        #expect(LaunchVetroControlIntent.authenticationPolicy == .requiresAuthentication)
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
        let entity = WidgetHostEntity(id: hostID, displayName: "Office Studio")
        _ = try await ConnectToHostIntent(host: entity).perform()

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

        _ = try await LaunchVetroControlIntent(host: entity).perform()
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.source == .controlCenter)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        _ = try await LaunchVetroControlIntent(host: nil).perform()
        #expect(store.surfaceLaunchCoordinator.pendingRequest?.target == .host(hostID))
    }

    @Test(
        "App Intents and AppShortcuts metadata omit Apple trademark terms [control:siri-app-intents-itms-90626]"
    )
    func appIntentsAndShortcutsMetadataOmitAppleTrademarkTerms() throws {
        let forbiddenTerms = [
            "macs?", "macbooks?", "imacs?", "macos", "osx", "iphones?", "ipads?", "ipados", "ios",
            "apple", "siri", "watch", "watchos", "tvos", "visionos",
            "airpods", "homepod", "carplay", "icloud", "facetime", "imessage",
            #"control\s+center"#
        ].joined(separator: "|")
        let regex = try NSRegularExpression(pattern: "(?i)(?<![A-Za-z])(\(forbiddenTerms))(?![A-Za-z])")

        #expect(Self.containsForbiddenSiriTerm("Connect to ${mac} in ${applicationName}", regex: regex))
        #expect(
            Self.containsForbiddenSiriTerm(
                "Open Vetro and connect to a paired Mac from Control Center.",
                regex: regex
            )
        )
        #expect(Self.containsForbiddenSiriTerm("ペアリング済みのMacに接続", regex: regex))
        #expect(Self.containsForbiddenSiriTerm("ペアリング済みのMacBookに接続", regex: regex))
        #expect(Self.containsForbiddenSiriTerm("iMac ${host} mit ${applicationName} öffnen", regex: regex))
        #expect(!Self.containsForbiddenSiriTerm("Connect to ${host} in ${applicationName}", regex: regex))
        #expect(!Self.containsForbiddenSiriTerm("Vetro を開いてペアリング済みのホストに接続します。", regex: regex))

        for key in Set(Self.clientIntentKeys).union(Self.widgetIntentKeys) {
            #expect(!Self.containsForbiddenSiriTerm(key, regex: regex), "Forbidden Siri term in key: \(key)")
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        try Self.assertShortcutsCatalogClean(repoRoot: repoRoot, regex: regex)
        try Self.assertCatalogIntentKeysClean(
            repoRoot: repoRoot,
            relativePath: "apps/ClientApple/Localizable.xcstrings",
            keys: Self.clientIntentKeys,
            regex: regex
        )
        try Self.assertCatalogIntentKeysClean(
            repoRoot: repoRoot,
            relativePath: "apps/ClientApple/Widgets/Localizable.xcstrings",
            keys: Self.widgetIntentKeys,
            regex: regex
        )
    }

    private static let expectedLanguages = [
        "de", "en-GB", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"
    ]

    private static let clientIntentKeys = [
        "Connect to a Computer",
        "Connect to Device Group",
        "Connect to Group",
        "Device Group",
        "Computer",
        "Lock or Sleep a Computer",
        "Lock",
        "Lock Computer",
        "Power Action",
        "Sleep",
        "Sleep Computer",
        "Wake Computer",
        "Opens Vetro with the screen of a computer.",
        "Locks a computer and does not open Vetro.",
        "Opens Vetro, then locks a computer or puts it to sleep.",
        "Opens Vetro with the screen of a computer.",
        "Opens the computers of a group in Vetro.",
        "Puts a computer to sleep and does not open Vetro.",
        "Wakes a computer on your network."
    ]

    private static let widgetIntentKeys = [
        "Connect to a Computer",
        "Computer",
        "Lock or Sleep a Computer",
        "Lock",
        "Lock Computer",
        "Power Action",
        "Sleep",
        "Sleep Computer",
        "Opens Vetro with the screen of a computer.",
        "Opens Vetro, then locks a computer or puts it to sleep.",
        "Choose a paired computer, then Lock or Sleep.",
        "Paired Computer",
        "Choose the computer that this widget opens.",
        "Opens Vetro with the screen of a computer.",
        "Computer Status",
        "Choose the computer that this widget shows.",
        "Refresh",
        "Vetro Quick Connect",
        "Choose the computer that this control opens.",
        "Opens Vetro with the screen of a computer."
    ]

    private static func assertWidgetSourcesHidePrivateNames(repoRoot: URL) throws {
        let hostWidgetSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroHostWidget.swift"),
            encoding: .utf8
        )
        #expect(hostWidgetSource.contains(".privacySensitive()"))
        #expect(hostWidgetSource.contains("WidgetPrivacyCopy.lockScreenText"))
        #expect(hostWidgetSource.contains("WidgetPrivacyCopy.lockScreenAccessibilityLabel"))
        #expect(hostWidgetSource.contains("WidgetHostTimelineBuilder.makeEntries"))
        #expect(hostWidgetSource.contains("WidgetPowerStatusCopy.homeScreenBadge"))

        for file in ["Widgets/VetroStatusWidget.swift", "WidgetShared/MacStatusView.swift"] {
            let source = try String(
                contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/" + file),
                encoding: .utf8
            )
            #expect(!source.contains("displayName"), "\(file)")
            #expect(!source.contains("groupName"), "\(file)")
        }

        let controlWidgetSource = try String(
            contentsOf: repoRoot.appendingPathComponent("apps/ClientApple/Widgets/VetroControlCenterWidget.swift"),
            encoding: .utf8
        )
        #expect(controlWidgetSource.contains("WidgetPrivacyCopy.controlCenterText"))
        #expect(controlWidgetSource.contains("WidgetPrivacyCopy.controlCenterAccessibilityLabel"))
        #expect(controlWidgetSource.contains("WidgetPrivacyCopy.controlCenterPowerText"))
        #expect(controlWidgetSource.contains("LaunchVetroControlIntent"))
        #expect(controlWidgetSource.contains("RunHostPowerControlIntent"))
        #expect(controlWidgetSource.contains("VetroControlCenterPowerWidget"))
        #expect(controlWidgetSource.contains("resolveConfiguredHost"))
        #expect(!controlWidgetSource.contains("OpenURLIntent"))
        #expect(!controlWidgetSource.contains("host.displayName"))
        #expect(!controlWidgetSource.contains("value.host.displayName"))
    }

    private static func containsForbiddenSiriTerm(_ text: String, regex: NSRegularExpression) -> Bool {
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func assertShortcutsCatalogClean(repoRoot: URL, regex: NSRegularExpression) throws {
        let shortcutsURL = repoRoot.appendingPathComponent("apps/ClientApple/AppShortcuts.xcstrings")
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: shortcutsURL)) as? [String: Any]
        let strings = try #require(doc?["strings"] as? [String: Any])
        #expect(strings.count == 7)
        for (phraseKey, rawEntry) in strings {
            #expect(!containsForbiddenSiriTerm(phraseKey, regex: regex))
            let entry = try #require(rawEntry as? [String: Any])
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for lang in expectedLanguages {
                let loc = try #require(localizations[lang] as? [String: Any])
                let unit = try #require(loc["stringUnit"] as? [String: Any])
                let value = try #require(unit["value"] as? String)
                #expect(!value.isEmpty)
                #expect(!containsForbiddenSiriTerm(value, regex: regex))
            }
        }
    }

    private static func assertCatalogIntentKeysClean(
        repoRoot: URL,
        relativePath: String,
        keys: [String],
        regex: NSRegularExpression
    ) throws {
        let url = repoRoot.appendingPathComponent(relativePath)
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(doc?["strings"] as? [String: Any])
        for key in keys {
            let entry = try #require(strings[key] as? [String: Any], "Missing \(key) in \(relativePath)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for lang in expectedLanguages {
                let loc = try #require(localizations[lang] as? [String: Any])
                let unit = try #require(loc["stringUnit"] as? [String: Any])
                let value = try #require(unit["value"] as? String)
                #expect(!value.isEmpty)
                #expect(!containsForbiddenSiriTerm(value, regex: regex))
            }
        }
    }
}
