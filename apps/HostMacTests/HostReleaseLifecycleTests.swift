import AppKit
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@MainActor
final class StubHostUpdateController: HostUpdateControlling {
    let availability: HostUpdateAvailability
    var canCheckForUpdates: Bool
    var includesBetaChannel: Bool
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?
    private(set) var checkForUpdatesCallCount = 0

    init(
        availability: HostUpdateAvailability,
        canCheckForUpdates: Bool? = nil,
        includesBetaChannel: Bool = false
    ) {
        self.availability = availability
        self.canCheckForUpdates = canCheckForUpdates ?? availability.isReady
        self.includesBetaChannel = includesBetaChannel
    }

    func checkForUpdates() {
        checkForUpdatesCallCount += 1
    }

    func simulateCanCheckChange(_ value: Bool) {
        canCheckForUpdates = value
        onCanCheckForUpdatesChange?(value)
    }
}

@MainActor
final class StubLaunchAtStartupManager: HostLaunchAtStartupManaging {
    var status: HostLaunchAtStartupStatus
    var nextSetResult: HostLaunchAtStartupStatus?
    var failWithError: LaunchAtStartupError?
    private(set) var setEnabledHistory: [Bool] = []
    private(set) var refreshCallCount = 0

    init(status: HostLaunchAtStartupStatus = .disabled) {
        self.status = status
    }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        setEnabledHistory.append(enabled)
        if let failWithError {
            throw failWithError
        }
        status = nextSetResult ?? (enabled ? .enabled : .disabled)
        return status
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        refreshCallCount += 1
        return status
    }
}

@Suite("Host Release Lifecycle, Sparkle Policy, and Startup Controls")
struct HostReleaseLifecycleTests {
    @Test(
        "Update config rejects test hosts, insecure feeds, and bad keys [control:host-sparkle-config-gate]"
    )
    func updateConfigurationEnforcesStrictBoundaries() {
        let validKey = Data(repeating: 0xAB, count: 32).base64EncodedString()
        let shortKey = Data(repeating: 0xAB, count: 16).base64EncodedString()
        let httpsFeed = "https://vetro.comonad.co.uk/appcast.xml"

        let testResult = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": httpsFeed, "SUPublicEDKey": validKey],
            isRunningUnderTests: true
        )
        #expect(testResult == .disabledForTests)

        let missingFeed = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": "   ", "SUPublicEDKey": validKey],
            isRunningUnderTests: false
        )
        #expect(missingFeed == .unconfigured(.missingFeedURL))

        let httpFeed = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": validKey],
            isRunningUnderTests: false
        )
        #expect(httpFeed == .unconfigured(.insecureFeedURL))

        let missingKey = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": httpsFeed, "SUPublicEDKey": ""],
            isRunningUnderTests: false
        )
        #expect(missingKey == .unconfigured(.missingPublicKey))

        let invalidKey = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": httpsFeed, "SUPublicEDKey": shortKey],
            isRunningUnderTests: false
        )
        #expect(invalidKey == .unconfigured(.invalidPublicKey))

        let validResult = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: ["SUFeedURL": httpsFeed, "SUPublicEDKey": validKey],
            isRunningUnderTests: false
        )
        #expect(
            validResult == .ready(
                feedURL: URL(string: httpsFeed) ?? URL(fileURLWithPath: "/"),
                publicEDKeyBase64: validKey
            )
        )
    }

    @Test("Release version formats footer string and detects prerelease channel defaults")
    func releaseVersionFormatsAndDetectsPrerelease() {
        let stable = HostReleaseVersion.from(
            infoDictionary: ["CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "10000999"]
        )
        #expect(stable.displayString == "v1.0.0 (10000999)")
        #expect(!stable.isPrerelease)

        let beta = HostReleaseVersion.from(
            infoDictionary: ["CFBundleShortVersionString": "0.2.0-beta.1", "CFBundleVersion": "200201"]
        )
        #expect(beta.displayString == "v0.2.0-beta.1 (200201)")
        #expect(beta.isPrerelease)
        #expect(HostUpdateChannel.stable.allowedSparkleChannels.isEmpty)
        #expect(HostUpdateChannel.beta.allowedSparkleChannels == ["beta"])
    }

    @Test("Test-host lifecycle bootstrap isolates Sparkle and SMAppService")
    @MainActor
    func lifecycleBootstrapIsolatesTests() {
        let validKey = Data(repeating: 0xCD, count: 32).base64EncodedString()
        let store = HostAppBootstrap.makeInitialLifecycleStore(
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            infoDictionary: [
                "CFBundleShortVersionString": "0.2.0-beta.1",
                "CFBundleVersion": "200201",
                "SUFeedURL": "https://vetro.comonad.co.uk/appcast.xml",
                "SUPublicEDKey": validKey
            ]
        )
        #expect(store.updateAvailability == .disabledForTests)
        #expect(!store.canCheckForUpdates)
        #expect(store.versionDisplayString == "v0.2.0-beta.1 (200201)")
        #expect(store.launchAtStartupStatus == .disabled)
        store.checkForUpdates()
        #expect(store.lastLifecycleError == nil)
    }

    @Test("Lifecycle store wires update checks, beta opt-in, and unconfigured guard")
    @MainActor
    func lifecycleStoreControlsUpdater() throws {
        let feedURL = try #require(
            URL(string: "https://vetro.comonad.co.uk/appcast.xml")
        )
        let validKey = Data(repeating: 0xEF, count: 32).base64EncodedString()
        let readyUpdater = StubHostUpdateController(
            availability: .ready(feedURL: feedURL, publicEDKeyBase64: validKey)
        )
        let startup = StubLaunchAtStartupManager(status: .disabled)
        let store = HostAppLifecycleStore(
            releaseVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999"),
            updateController: readyUpdater,
            launchAtStartupManager: startup
        )

        #expect(store.canCheckForUpdates)
        store.checkForUpdates()
        #expect(readyUpdater.checkForUpdatesCallCount == 1)

        store.setIncludesBetaUpdates(true)
        #expect(store.includesBetaUpdates)
        #expect(readyUpdater.includesBetaChannel)

        readyUpdater.simulateCanCheckChange(false)
        #expect(!store.canCheckForUpdates)
        store.checkForUpdates()
        #expect(readyUpdater.checkForUpdatesCallCount == 1)
    }

    @Test("Startup toggle syncs approval state and rolls back on registration error [control:host-launch-at-startup]")
    @MainActor
    func launchAtStartupHandlesApprovalAndErrors() {
        let updater = StubHostUpdateController(availability: .unconfigured(.missingPublicKey))
        let startup = StubLaunchAtStartupManager(status: .disabled)
        let store = HostAppLifecycleStore(
            releaseVersion: HostReleaseVersion(marketingVersion: "0.1.0", buildNumber: "1"),
            updateController: updater,
            launchAtStartupManager: startup
        )

        startup.nextSetResult = .requiresApproval
        store.setLaunchAtStartup(true)
        #expect(store.launchAtStartupStatus == .requiresApproval)
        #expect(!store.isLaunchAtStartupEnabled)
        #expect(store.needsStartupApprovalGuidance)
        #expect(store.lastLifecycleError == nil)

        startup.nextSetResult = .enabled
        store.setLaunchAtStartup(true)
        #expect(store.launchAtStartupStatus == .enabled)
        #expect(store.isLaunchAtStartupEnabled)
        #expect(!store.needsStartupApprovalGuidance)

        startup.failWithError = .unregistrationFailed("service denied")
        store.setLaunchAtStartup(false)
        #expect(store.launchAtStartupStatus == .enabled)
        #expect(store.isLaunchAtStartupEnabled)
        #expect(startup.refreshCallCount == 1)
        #expect(store.lastLifecycleError
            == "Vetro still starts with the Mac. Turn it off in System Settings > General > Login Items.")
    }

    @Test("Opening the General pane refreshes startup status changed in System Settings")
    @MainActor
    func openingGeneralPaneRefreshesExternalStartupChanges() async throws {
        let updater = StubHostUpdateController(availability: .unconfigured(.missingPublicKey))
        let startup = StubLaunchAtStartupManager(status: .disabled)
        let store = HostAppLifecycleStore(
            releaseVersion: HostReleaseVersion(marketingVersion: "0.1.0", buildNumber: "1"),
            updateController: updater,
            launchAtStartupManager: startup
        )

        startup.status = .requiresApproval
        #expect(store.launchAtStartupStatus == .disabled)

        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let hostView = NSHostingView(rootView: GeneralPane(lifecycleStore: store, controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostView
        window.orderFront(nil)
        hostView.layoutSubtreeIfNeeded()
        try await waitUntilMain { startup.refreshCallCount >= 1 }
        window.orderOut(nil)

        #expect(startup.refreshCallCount >= 1)
        #expect(store.launchAtStartupStatus == .requiresApproval)
        #expect(store.needsStartupApprovalGuidance)
    }
}
