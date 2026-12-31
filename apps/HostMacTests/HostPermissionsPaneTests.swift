import AppKit
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host Permissions pane")
@MainActor
struct HostPermissionsPaneTests: CleanupScanReading {
    @Test("A permission that nobody checked shows Not Checked, not Allowed")
    func uncheckedPermissionIsNotAllowed() throws {
        let controller = try makeDeniedHost()

        #expect(HostPermission.allCases.allSatisfy { controller.permissionStateWord($0) == "Not Checked" })
    }

    @Test("Opening the Permissions pane reads each permission from macOS")
    func openingThePaneReadsEachPermission() async throws {
        let controller = try makeDeniedHost()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PermissionsPane(controller: controller))
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        try await waitUntilMain {
            HostPermission.allCases.map(controller.permissionStateWord)
                == ["Not Allowed", "Not Allowed", "Not Checked"]
        }

        #expect(controller.permissionLine(.screenRecording).hasPrefix("A phone sees no screen."))
        #expect(controller.permissionLine(.accessibility).hasPrefix("A phone can only watch."))
        #expect(controller.permissionLine(.localNetwork) == HostFunction.localNetwork.sentence)
    }

    @Test(
        "The screen row gives the time of the last picture and Check Now [control:host-permissions-check]",
        arguments: [
            (HostScreenAccess.works(.sample), HostScreenCheck.idle, ["Checked today", "Check Now"]),
            (.works(.sample), .failed, ["No picture. Try again.", "Check Now"]),
            (.refused, .idle, ["Not Allowed", "Ask Again"]),
            (.refused, .failed, ["No picture. Try again.", "Ask Again"]),
            (.refused, .running, ["Checking", "Ask Again"])
        ]
    )
    func screenRowSaysWhatIsProven(access: HostScreenAccess, check: HostScreenCheck, words: [String]) throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        controller.sharing.screenServices.now = { ScreenProof.sample.takenAt }
        controller.sharing.screen = access
        controller.sharing.screenCheck = check
        let text = try visibleText(
            of: PermissionsPane(controller: controller).frame(width: 640, height: 560),
            size: CGSize(width: 640, height: 560),
            expecting: words
        )
        #expect(text.showsAll, "\(text)")
        #expect(text.lacks(check == .running ? "Not Allowed" : "Checking"))
    }

    @Test("Permissions pane shows App Management row with Privacy and Security button")
    func permissionsPaneShowsAppManagementRowAndPrivacyButton() throws {
        let controller = try makeDeniedHost()
        let text = try visibleText(
            of: PermissionsPane(controller: controller).frame(width: 640, height: 560),
            size: CGSize(width: 640, height: 560),
            expecting: ["App Management", "Open Privacy & Security"]
        )
        #expect(text.contains("App Management"))
        #expect(text.contains("Open Privacy & Security"))
        #expect(
            PermissionsPane.appManagementSettingsURL?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
        )
    }

    @Test("The Permissions pane names Full Disk Access as optional and opens its page")
    func permissionsPaneNamesFullDiskAccess() throws {
        let text = try visibleText(
            of: PermissionsPane(controller: makeDeniedHost()).frame(width: 640, height: 640),
            size: CGSize(width: 640, height: 640),
            expecting: ["Full Disk Access", "Open Full Disk Access"]
        )
        #expect(text.contains("Full Disk Access"))
        #expect(text.contains("Open Full Disk Access"))
        #expect(HostFunction.fullDiskAccess.sentence
            == "Optional. Free Up Space then also finds the Trash, old installers and large files.")
        #expect(
            PermissionsPane.fullDiskAccessSettingsURL?.absoluteString
                == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        )
    }

    @Test("The Permissions pane counts the groups that a scan skips [control:permissions-skipped-groups]")
    func permissionsPaneCountsTheSkippedGroups() throws {
        let fixture = try CleanMacFixture()
        fixture.system.change { $0.access = .ownFolders }
        let groups = scan(fixture.scanner()).map(\.group)
        let skipped = groups.filter { $0.content == .needsFullDiskAccess }

        #expect(!skipped.isEmpty)
        #expect(skipped.map(\.kind) == CleanupAccess.ownFolders.skippedKinds)
        #expect(PermissionsPane.diskAccessLine.hasSuffix(
            "Without it, Free Up Space skips \(skipped.count) of \(groups.count) groups."
        ))
    }

    private func makeDeniedHost() throws -> HostSessionController {
        try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: false),
            screenRecordingChecker: StubScreenRecordingChecker(granted: false),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
    }
}
