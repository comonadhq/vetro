import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host menu bar panel")
@MainActor
struct HostMenuBarTests {
    @Test("The menu bar names Vetro for Mac, and its footer shows the release version with one v")
    func footerShowsTheReleaseVersionOnce() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)

        let text = try visibleText(of: HostMenuBarView(
            controller: host,
            lifecycleStore: makeTestLifecycleStore(),
            settingsRoute: .constant(.remoteAccess)
        ))

        #expect(text.contains("Vetro for Mac"))
        #expect(text.localizedCaseInsensitiveContains("v1.0.0 (42)"))
        #expect(!text.localizedCaseInsensitiveContains("Version v"))
    }

    @Test("The first text of the panel says if a phone can connect [control:host-status-first]")
    func firstTextSaysIfAPhoneCanConnect() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)

        let text = try visibleText(of: HostMenuBarView(
            controller: host,
            lifecycleStore: makeTestLifecycleStore(),
            settingsRoute: .constant(.remoteAccess)
        ))

        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(words.hasPrefix("A phone cannot connect. Finish the setup."), "\(words.prefix(80))")
    }
}
