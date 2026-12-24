import AppKit
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host Setup Screen")
@MainActor
struct HostSetupViewTests {
    private static let setupTexts = [
        "A phone cannot connect. Finish the setup.",
        "Set Up Vetro for Mac",
        "Start With the Mac",
        "Share by Itself",
        "Vetro cannot start before that",
        "Confirm"
    ]

    @Test("The window shows only the setup until the owner confirms it [control:host-setup-screen]")
    func windowShowsTheSetupFirst() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let text = try visibleText(
            of: HostSettingsView(
                controller: host,
                lifecycleStore: makeTestLifecycleStore(),
                route: .constant(.remoteAccess)
            ),
            expecting: Self.setupTexts
        )

        #expect(Self.setupTexts.allSatisfy { text.contains($0) }, "\(text)")
        #expect(!text.contains("Remote Access"))
    }

    @Test("A phone that connects before the setup can lose its control there [control:host-setup-view-only]")
    func setupShowsViewOnlyWhileTheMacShares() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        func setupText() throws -> String {
            try visibleText(
                of: HostSettingsView(
                    controller: host,
                    lifecycleStore: makeTestLifecycleStore(),
                    route: .constant(HostSettingsRoute(.viewOnly))
                ),
                expecting: ["Set Up Vetro for Mac"]
            )
        }
        #expect(try !setupText().contains(HostFunction.viewOnly.title))

        try await host.startHosting(port: 0)

        #expect(host.sharing.wish == .notSet)
        #expect(try setupText().contains(HostFunction.viewOnly.title))
        await host.stopHosting()
    }

    @Test("A link to View-Only shows its row in the setup [control:host-setup-shows-row]")
    func linkToViewOnlyShowsItsRow() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        try await host.startHosting(port: 0)
        let opened = OpenedRoute()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HostSettingsView(
            controller: host,
            lifecycleStore: makeTestLifecycleStore(),
            route: Binding(get: { opened.route }, set: { opened.route = $0 })
        ))
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        try await waitUntilMain { opened.route.shown == nil }

        await host.stopHosting()
    }

    @Test("Confirm saves both choices one time and opens the next step [control:host-setup-confirm]")
    func confirmSavesBothChoices() async {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let startupItem = InertLaunchAtStartupManager()
        #expect(host.sharing.settings.wish == .notSet)

        let next = await host.confirmSetup(
            HostSetupChoices(startsWithMac: true, sharesByItself: true),
            lifecycleStore: makeTestLifecycleStore(startsWithMac: startupItem)
        )

        #expect(host.sharing.settings.wish == .on)
        #expect(startupItem.status == .enabled)
        #expect(next == .pairDevice)
    }

    @Test("A setup with no change turns both switches on [control:host-setup-defaults]")
    func setupWithNoChangeTurnsBothOn() async {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        let startupItem = InertLaunchAtStartupManager()

        _ = await host.confirmSetup(
            HostSetupChoices(),
            lifecycleStore: makeTestLifecycleStore(startsWithMac: startupItem)
        )

        #expect(host.sharing.settings.wish == .on)
        #expect(startupItem.status == .enabled)
    }

    @Test("After the setup, the window still starts with the status line [control:host-status-window]")
    func windowStartsWithTheStatusLineAfterTheSetup() throws {
        let window = HostSettingsView(
            controller: makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .off)),
            lifecycleStore: makeTestLifecycleStore(),
            route: .constant(HostSettingsRoute(pane: .general))
        )
        let text = try visibleText(
            of: window.frame(width: 880, height: 680).frame(width: 240, alignment: .leading),
            size: CGSize(width: 240, height: 680),
            expecting: ["A phone cannot connect", "Start Sharing"]
        )

        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(words.hasPrefix("A phone cannot connect"), "\(words.prefix(80))")
    }

    @Test("A failed login item opens General, and sharing stays off when the owner turns it off")
    func failedLoginItemOpensGeneral() async {
        let host = makeRemoteSetupHost(hostTailnet: nil)

        let lifecycleStore = makeTestLifecycleStore(startsWithMac: RefusingStartupManager())
        let next = await host.confirmSetup(
            HostSetupChoices(startsWithMac: true, sharesByItself: false),
            lifecycleStore: lifecycleStore
        )
        lifecycleStore.refreshLaunchAtStartupStatus()

        #expect(host.sharing.settings.wish == .off)
        #expect(next == HostSettingsRoute(pane: .general))
        #expect(lifecycleStore.lastLifecycleError
            == "Vetro cannot start with the Mac. Allow it in System Settings > General > Login Items.")
    }
}

@MainActor
private final class RefusingStartupManager: HostLaunchAtStartupManaging {
    let status = HostLaunchAtStartupStatus.disabled

    func setEnabled(_: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        throw .registrationFailed("no permission")
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        status
    }
}

@MainActor
private final class OpenedRoute {
    var route = HostSettingsRoute(.viewOnly)
}
