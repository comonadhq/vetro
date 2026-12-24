import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

enum PaneFixture: View {
    case general
    case devices
    case approvals
    case approvalsWaiting
    case permissions
    case permissionsSomeApps
    case permissionsShortcutWarning

    var body: some View {
        PaneScreen(fixture: self)
    }

    fileprivate var pane: HostSettingsPane {
        switch self {
        case .general: .general
        case .devices: .devices
        case .approvals, .approvalsWaiting: .approvals
        case .permissions, .permissionsSomeApps, .permissionsShortcutWarning: .permissions
        }
    }

    @MainActor
    fileprivate func makeHost() throws -> HostSessionController {
        switch self {
        case .general:
            return makeRemoteSetupHost(hostTailnet: nil)
        case .devices:
            let host = try RemoteAccessFixture.signedIn.makeHost()
            host.pairedPeers.append(makePairedPeer(name: "iPhone 15", tailnetNodeID: nil))
            return host
        case .approvals:
            return makeRemoteSetupHost(hostTailnet: nil)
        case .approvalsWaiting:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.approvalTest = .waiting(deviceName: "iPhone 18 Pro")
            return host
        case .permissions:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.screenRecordingPermission = .allowed
            host.accessibilityPermission = .notAllowed
            host.gestureShortcutCheckResult = .allMatching
            return host
        case .permissionsSomeApps:
            let host = makeRemoteSetupHost(
                hostTailnet: nil,
                accessibilityChecker: MutableAccessibilityChecker(trusted: true, chosenApps: ["com.apple.finder"])
            )
            host.screenRecordingPermission = .allowed
            host.accessibilityPermission = .someApps
            host.gestureShortcutCheckResult = .allMatching
            host.isHosting = true
            host.listeningPort = 47800
            return host.sharingForScreens()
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
            host.screenRecordingPermission = .allowed
            host.accessibilityPermission = .allowed
            host.recheckGestureShortcuts()
            return host
        }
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
        let stores = Result { try (fixture.makeHost().sharingForScreens(), fixture.makeLifecycleStore()) }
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
            .frame(width: 880, height: 560)
        case let .failure(error):
            Text(verbatim: "The \(fixture) fixture failed: \(error)")
        }
    }
}
