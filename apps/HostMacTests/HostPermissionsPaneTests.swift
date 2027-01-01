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

    @Test("App Management and Full Disk Access are optional, and the unlock has left [control:permissions-optional]")
    func optionalRowsComeLast() throws {
        let words = ["Optional", "App Management", "Full Disk Access", "Open Settings", "Gesture Shortcuts"]
        let text = try visibleText(
            of: PermissionsPane(controller: makeDeniedHost()), size: CGSize(width: 640, height: 720), expecting: words
        )
        #expect(text.showsAll, "\(text)")
        for gone in ["Unlock With iPhone", "Password"] {
            #expect(text.lacks(gone), "\(gone)")
        }
        #expect(
            PermissionsPane.appManagementSettingsURL?.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
        )
        #expect(
            PermissionsPane.fullDiskAccessSettingsURL?.absoluteString
                == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        )
    }

    @Test("Approvals has Unlock and Passwords as its second card, also before the setup [control:unlock-second-card]")
    func unlockIsTheSecondCard() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let words = [
            "Ask on Your Phone", "Unlock and Passwords", "Unlock With iPhone", "This Mac stores no login password",
            "Fill Mac Password Prompts", "Turn on Unlock With iPhone first"
        ]
        let text = try visibleText(
            of: ApprovalsPane(controller: host), size: CGSize(width: 640, height: 760), expecting: words
        )
        #expect(text.showsAll, "\(text)")
        #expect(!host.biometricUnlock.isPromptFillEnabled)
        let lines = [(true, true), (true, false), (false, false)].map(RemoteUnlockSection.promptFillLine)
        #expect(lines[0].contains("also turns off the unlock and deletes the saved password"))
        #expect(lines[1] == "Set up Unlock With iPhone again first.")
        #expect(lines[2].hasPrefix("Turn on Unlock With iPhone first."))
    }

    @Test("The status line gives its steps one time on the pane that has them [control:status-steps-once]")
    func statusGivesTheStepsOnce() throws {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            accessibilityChecker: MutableAccessibilityChecker(trusted: true, chosenApps: ["com.apple.finder"])
        )
        host.sharing.screen = .works(.sample)
        host.accessibilityPermission = .someApps
        _ = host.listeningForScreens().sharingForScreens()
        let steps = "Then add it again"
        for pane in [HostSettingsPane.permissions, .general] {
            let view = HostConnectStatusView(
                controller: host,
                lifecycleStore: makeTestLifecycleStore(),
                stepsOnThisScreen: pane.connectSteps,
                explainsStepsHere: pane.explainsConnectSteps
            ) { _ in }
            let text = try visibleText(of: view, size: CGSize(width: 230, height: 320), expecting: ["control only"])
            #expect(text.showsAll, "\(text)")
            #expect(text.lacks(steps) == (pane == .permissions), "\(pane) \(text)")
        }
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
