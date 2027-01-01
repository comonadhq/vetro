import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension ClientMenuCommandTests {
    @Test("Recent holds the last 5 commands of each app, the newest first [control:client-menu-recent]")
    func recentHoldsTheLastFive() async throws {
        let phone = try await MenuPhone.start(keeping: ["Close"])
        let other = try MenuCommandName(app: FrontmostAppBundleID("com.example.other"), path: ["View", "Zoom In"])
        phone.store.productivity.menus.ran(other)
        for title in ["New", "Open", "Save", "Print", "Undo", "Redo"] {
            try phone.store.productivity.menus.ran(phone.command(title))
        }
        #expect(titles(on: phone.store) == ["Redo", "Undo", "Print", "Save", "Open"])

        try phone.store.productivity.menus.ran(phone.command("Save"))
        #expect(titles(on: phone.store) == ["Save", "Redo", "Undo", "Print", "Open"])
        let before = phone.store.menus.recent
        try phone.store.productivity.menus.ran(phone.command("Save"))
        #expect(phone.store.menus.recent == before)

        try phone.store.productivity.menus.ran(phone.command("Close"))
        #expect(titles(on: phone.store) == ["Save", "Redo", "Undo", "Print"])
        #expect(phone.store.startCommandsOfFrontApp.map(\.title) == ["Close", "Save", "Redo", "Undo", "Print"])

        try await phone.receive(.frontmostApp(other.app))
        try await phone.wait { phone.store.frontmostAppBundleID == other.app }
        #expect(titles(on: phone.store) == ["Zoom In"])
        await phone.stop()
    }

    @Test("App Lock and the end of the Session delete the recent commands [control:client-menu-recent-lock]")
    func recentEndsWithTheLock() async throws {
        let lock = privacyLock(isOn: false)
        let phone = try await MenuPhone.start(keeping: [], lock: lock)
        try phone.store.productivity.menus.ran(phone.command("Save"))
        phone.store.openMenuSearch()
        phone.store.closeMenuSearch()
        #expect(titles(on: phone.store) == ["Save"])

        #expect(lock.enableLock())
        await phone.store.handleScenePhaseChange(.background)
        #expect(lock.isLocked)
        #expect(phone.store.menus.recent.isEmpty)
        #expect(phone.store.menus.sent == nil)

        await phone.store.handleScenePhaseChange(.active)
        #expect(await phone.store.unlockWithFaceID())
        try phone.store.productivity.menus.ran(phone.command("Save"))
        await phone.stop()
        #expect(phone.store.menus.recent.isEmpty)
    }

    @Test("The start page has one order and opens no keyboard over it [control:client-menu-start-page]")
    func startPageHasOneOrder() async throws {
        let phone = try await MenuPhone.start(keeping: ["Close"])
        try phone.store.productivity.menus.ran(phone.command("Save"))
        let key = try #require(phone.store.activeConnectedHostPublicKeyHex)
        let window = try WindowDescriptor(
            identity: WindowIdentity(windowID: 1, ownerPID: 9, catalogRevision: 1),
            title: "Notes",
            applicationName: "Editor",
            bundleID: MenuPhone.appID().value,
            availability: .visible
        )
        phone.store.firstScreen.windows[key] = RecentWindows(
            all: [RecentWindow(window)], frontApp: nil, atUnixSeconds: phone.store.clock()
        )
        #expect(phone.store.nameOfTheFrontApp == "Editor")

        let lines = try await recognizeRenderedLines(in: sheet(phone.store), style: .light)
        let places = ["Editor", "Pinned", "Close", "Recent", "Save", "Ask Vetro", "Dictate"].map { name in
            lines.first { $0.text.contains(name) }?.midYFromTop
        }
        #expect(!places.contains(nil), "\(lines.map(\.text))")
        #expect(places.compactMap(\.self) == places.compactMap(\.self).sorted(), "\(lines.map(\.text))")

        #expect(try await opensTheKeyboard(sheet(phone.store)) == false)
        phone.store.productivity.menus = ClientMenuState()
        try phone.store.setKept(false, phone.command("Close"))
        #expect(try await opensTheKeyboard(sheet(phone.store)))
        await phone.stop()
    }

    @Test("A command that ran has a message with its name, which ends by itself [control:client-menu-sent]")
    func sentCommandShows() async throws {
        let phone = try await MenuPhone.start()
        let save = try phone.command("Save")
        let first = Task { await phone.store.runMenuCommand(save) }
        try await phone.wait { await phone.runs().count == 1 }
        #expect(!phone.store.openMessages.contains { $0.id.kind == .menuNotice })
        try await phone.receive(.menuRunResult(requestID: #require(phone.runs().last).id, .pressed))
        try await phone.wait { phone.store.menus.sent == save }
        let message = try #require(phone.store.openMessages.first { $0.id.kind == .menuNotice })
        #expect(message.words == "Sent to the Mac: Save")
        #expect(message.endsByItself)
        phone.store.endMessages([message.id])
        #expect(!phone.store.openMessages.contains { $0.id.kind == .menuNotice })

        let second = Task { await phone.store.runMenuCommand(save) }
        try await phone.wait { await phone.runs().count == 2 }
        try await phone.receive(.menuRunResult(requestID: #require(phone.runs().last).id, .commandOff))
        try await phone.wait { phone.store.menus.notice != nil }
        #expect(phone.store.menus.sent == nil)
        #expect(phone.store.openMessages.first { $0.id.kind == .menuNotice }?.endsByItself == false)
        #expect(phone.store.menus.recent == [save])
        first.cancel()
        second.cancel()
        await phone.stop()
    }

    private func titles(on store: WorkspaceStore) -> [String] {
        store.recentCommandsOfFrontApp.map(\.title)
    }

    private func sheet(_ store: WorkspaceStore) -> CommandsSheetView {
        CommandsSheetView(
            store: store,
            facts: store.functionFacts,
            actions: [],
            openHome: { _ in },
            closeThen: { _ in }
        )
    }

    private func opensTheKeyboard(_ sheet: CommandsSheetView) async throws -> Bool {
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: sheet)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "the search field") {
                FoldablePoseLayoutTests.firstSubview(ofType: UITextField.self, in: window) != nil
            }
            try await Task.sleep(for: .milliseconds(600))
            return FoldablePoseLayoutTests.firstSubview(ofType: UITextField.self, in: window)?.isFirstResponder == true
        }
    }
}
