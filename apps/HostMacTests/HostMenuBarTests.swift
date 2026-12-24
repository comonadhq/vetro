import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host menu bar panel")
@MainActor
struct HostMenuBarTests {
    @Test("The menu bar names Vetro for Mac, and its footer shows the release version with one v")
    func footerShowsTheReleaseVersionOnce() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let version = HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "42").displayString

        let text = try visibleText(of: HostMenuBarView(
            controller: host,
            version: version,
            settingsRoute: .constant(.remoteAccess)
        ))

        #expect(text.contains("Vetro for Mac"))
        #expect(text.localizedCaseInsensitiveContains("v1.0.0 (42)"))
        #expect(!text.localizedCaseInsensitiveContains("Version v"))
    }
}
