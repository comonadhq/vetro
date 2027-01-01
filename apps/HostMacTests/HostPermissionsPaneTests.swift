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
