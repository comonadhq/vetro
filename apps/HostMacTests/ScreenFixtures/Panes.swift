import AgentHook
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

enum PaneFixture: View {
    case general
    case devices
    case ask
    case askOff
    case approvals
    case approvalsAlertsOn
    case approvalsWaiting
    case approvalsAgentOn
    case approvalsAgentPaused
    case approvalsAgentUnreadable
    case permissions
    case permissionsSomeApps
    case permissionsScreenRefused
    case permissionsShortcutWarning

    var body: some View {
        PaneScreen(fixture: self)
    }

    fileprivate var pane: HostSettingsPane {
        switch self {
        case .general: .general
        case .devices: .devices
        case .ask, .askOff: .ask
        case .approvals, .approvalsAlertsOn, .approvalsWaiting, .approvalsAgentOn, .approvalsAgentPaused,
             .approvalsAgentUnreadable: .approvals
        case .permissions, .permissionsSomeApps, .permissionsScreenRefused, .permissionsShortcutWarning: .permissions
        }
    }

    fileprivate var height: CGFloat {
        switch self {
        case .general, .approvalsAgentOn, .approvalsAgentPaused, .approvalsAgentUnreadable: 720
        default: 560
        }
    }

    @MainActor
    fileprivate func makeHost() throws -> HostSessionController {
        switch self {
        case .general, .ask, .askOff:
            return Self.host(withAsk: self == .general ? nil : self == .ask)
        case .approvals, .approvalsAlertsOn:
            return Self.hostWithAlerts(isOn: self == .approvalsAlertsOn)
        case .devices:
            let host = try RemoteAccessFixture.signedIn.makeHost()
            host.pairedPeers.append(makePairedPeer(name: "iPhone 15", tailnetNodeID: nil, pairedAt: 1_796_256_000))
            return host
        case .approvalsWaiting:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.approvalTest = .waiting(deviceName: "iPhone 18 Pro")
            return host
        case .approvalsAgentOn, .approvalsAgentPaused:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.agentHook.services.settings.save(AgentHookPlace.settings())
            host.agentHook.server = AgentHookServer(path: "") { _, _ in }
            for _ in 1 ... (self == .approvalsAgentPaused ? AgentHookPause.mostRefusals : 1) {
                host.agentHook.pause.note(isRefusal: true, at: .now)
            }
            return host
        case .approvalsAgentUnreadable:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.agentHook.problem = .settingsNotReadable
            return host
        case .permissions, .permissionsScreenRefused:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.sharing.screen = self == .permissionsScreenRefused ? .refused : .works(.sample)
            host.accessibilityPermission = .allowed
            host.gestureShortcutCheckResult = .allMatching
            return host
        case .permissionsSomeApps:
            let host = makeRemoteSetupHost(
                hostTailnet: nil,
                accessibilityChecker: MutableAccessibilityChecker(trusted: true, chosenApps: ["com.apple.finder"])
            )
            host.sharing.screen = .works(.sample)
            host.accessibilityPermission = .someApps
            host.gestureShortcutCheckResult = .allMatching
            return host
        case .permissionsShortcutWarning:
            let host = HostSessionController(
                hostStaticKey: NoisePrivateKey(),
                hostName: "Studio Mac",
                enableBonjour: false,
                peerStore: InMemoryPeerStore(),
                accessibilityChecker: StubAccessibilityChecker(trusted: true),
                screenRecordingChecker: StubScreenRecordingChecker(granted: true),
                tailnetSettings: .inMemory(),
                productivityServices: HostProductivityServices(
                    gestureShortcutReader: FixtureSymbolicHotKeyReader(
                        entries: Self.sampleShortcutMismatchEntries
                    )
                )
            )
            host.sharing.screen = .works(.sample)
            host.accessibilityPermission = .allowed
            host.recheckGestureShortcuts()
            return host
        }
    }

    @MainActor
    private static func host(withAsk isOn: Bool?) -> HostSessionController {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        guard let isOn else { return host }
        host.accessibilityPermission = .allowed
        host.turnAsk(isOn)
        return host
    }

    @MainActor
    private static func hostWithAlerts(isOn: Bool) -> HostSessionController {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.alerts = HostAlertState(services: HostAlertServices(
            settings: HostAlertSettings(),
            sender: AlertRecorder()
        ))
        host.turnAlerts(isOn)
        return host
    }

    static var sampleShortcutMismatchEntries: [Int: RawSymbolicHotKeyEntry] {
        var entries = HostGestureShortcutChecker.defaultMatchingEntries()
        entries[32] = RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil)
        entries[33] = RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 125, modifierMask: 0x100000)
        return entries
    }

    @MainActor
    fileprivate func makeLifecycleStore() throws -> HostAppLifecycleStore {
        let feedURL = try #require(URL(string: "https://example.com/appcast.xml"))
        return HostAppLifecycleStore(
            releaseVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999"),
            updateController: StubHostUpdateController(
                availability: .ready(
                    feedURL: feedURL,
                    publicEDKeyBase64: Data(repeating: 0xEF, count: 32).base64EncodedString()
                )
            ),
            launchAtStartupManager: StubLaunchAtStartupManager(status: .enabled)
        )
    }
}

private struct FixtureSymbolicHotKeyReader: SymbolicHotKeyReading {
    let entries: [Int: RawSymbolicHotKeyEntry]

    func readSymbolicHotKeys() -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError> {
        .success(entries)
    }
}

private struct PaneScreen: View {
    let fixture: PaneFixture
    @State private var stores: Result<(HostSessionController, HostAppLifecycleStore), any Error>

    init(fixture: PaneFixture) {
        self.fixture = fixture
        let stores = Result {
            let host = try fixture.makeHost().listeningForScreens().sharingForScreens()
            return try (host, fixture.makeLifecycleStore())
        }
        if case let .failure(error) = stores {
            Issue.record(error, Comment(rawValue: "the \(fixture) pane fixture failed"))
        }
        _stores = State(initialValue: stores)
    }

    var body: some View {
        switch stores {
        case let .success((controller, lifecycleStore)):
            HostSettingsView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                route: .constant(HostSettingsRoute(pane: fixture.pane))
            )
            .frame(width: 880, height: fixture.height)
        case let .failure(error):
            Text(verbatim: "The \(fixture) fixture failed: \(error)")
        }
    }
}

struct AgentHookSheetFixture: View {
    @State private var host = makeRemoteSetupHost(hostTailnet: nil)
    @State private var change: AgentHookChange?

    init() {
        let settings = Data("{\n  \"model\": \"opus\"\n}\n".utf8)
        let before = try? AgentHookSettings(settings)
        let after = try? before?.turningOn(helper: "/Applications/Vetro for Mac.app" + AgentHookSettings.helperPath)
        let change = after.map {
            AgentHookChange(file: AgentHookPlace.settings(), before: before, withoutVetro: before, after: $0)
        }
        _change = State(initialValue: change)
    }

    var body: some View {
        if let change {
            AgentHookSheet(controller: host, change: change)
        }
    }
}

enum AskSheetFixture: View {
    case microphone, skippedApps, assistants(DesktopClient), advanced(AskAdvancedSheet.Page)

    var body: some View {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let options = host.ask.services.preferences
        switch self {
        case .microphone:
            AskMicrophoneSheet(mac: host.withAsk(), options: options)
        case .skippedApps:
            AskSkippedAppsSheet(mac: host.withAsk(), options: options.skippingForScreens())
        case let .assistants(client):
            AskAssistantsSheet(
                mac: host.withAsk(), setup: DesktopToolSetup(bundle: "/Applications/Vetro for Mac.app"), client: client
            )
        case let .advanced(page):
            AskAdvancedSheet(mac: host.withAsk(), options: options, page: page)
        }
    }
}

private extension HostSessionController {
    func withAsk() -> HostSessionController {
        turnAsk(true)
        return self
    }
}

private extension DesktopPreferences {
    func skippingForScreens() -> DesktopPreferences {
        blocked = ["com.example.bank": "Bank"]
        guided = ["com.example.letter": "Letter"]
        return self
    }
}
