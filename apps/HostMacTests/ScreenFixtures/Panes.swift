import Foundation
import SwiftUI
import Testing
@testable import VetroHost

enum PaneFixture: View {
    case general
    case devices
    case permissions

    var body: some View {
        PaneScreen(fixture: self)
    }

    fileprivate var pane: HostSettingsPane {
        switch self {
        case .general: .general
        case .devices: .devices
        case .permissions: .permissions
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
        case .permissions:
            let host = makeRemoteSetupHost(hostTailnet: nil)
            host.accessibilityBannerMessage =
                "Accessibility permission is missing. Vetro Host is in forced view-only mode."
            return host
        }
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

private struct PaneScreen: View {
    let fixture: PaneFixture
    @State private var stores: Result<(HostSessionController, HostAppLifecycleStore), any Error>

    init(fixture: PaneFixture) {
        self.fixture = fixture
        let stores = Result { try (fixture.makeHost(), fixture.makeLifecycleStore()) }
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
