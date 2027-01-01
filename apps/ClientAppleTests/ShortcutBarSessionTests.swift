import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Shortcut Bar in a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ShortcutBarSessionTests {
    private static let jump = OwnShortcut(
        name: "Jump",
        keyStroke: ShortcutKeyStroke(scancode: 0x7E, modifiers: [.command])
    )

    @Test("An own key sends one press and one release, and View Only sends nothing [control:own-shortcut-sends]")
    func ownKeySends() async throws {
        try await withPhone { phone in
            await phone.store.press(.own(Self.jump), in: .otherApps)
            #expect(await phone.keys() == [
                .key(scancode: 0x7E, isDown: true, modifiers: [.command]),
                .key(scancode: 0x7E, isDown: false, modifiers: [])
            ])
            phone.store.connectionState = .connected(hostName: "Mac", displays: [], hostInputEnabled: false)
            await phone.store.press(.own(Self.jump), in: .otherApps)
            #expect(await phone.keys().count == 2)
        }
    }

    @Test("The next Session shows the saved bar before the Mac names an app [control:shortcut-bar-next-session]")
    func barReturnsInTheNextSession() async throws {
        try await withDefaults { defaults in
            let first = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
            let hostKey = try #require(first.store.activeConnectedHostPublicKeyHex)
            first.store.saveOwnShortcut(Self.jump, replacing: nil, in: .otherApps)
            await first.store.disconnect(reason: "test")

            let next = try await KeyboardToolbarTests().makeConnectedToolbarStore(
                defaults: defaults,
                publicKeyHex: hostKey
            )
            #expect(next.store.isShortcutBarVisible)
            #expect(next.store.frontmostAppBundleID == nil)
            #expect(next.store.shownShortcutKeys.first == .own(Self.jump))
            await next.store.disconnect(reason: "test complete")

            let otherMac = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
            #expect(otherMac.store.shownShortcutKeys == ShortcutPreset.universal.actions.map(ShortcutBarKey.preset))
            otherMac.store.activeConnectedHostPublicKeyHex = hostKey
            otherMac.store.loadShortcutKeys()
            #expect(otherMac.store.shownShortcutKeys.first == .own(Self.jump))
            await otherMac.store.disconnect(reason: "test complete")
        }
    }

    @Test("The bar is on for a person with no choice, and a saved choice stays [control:shortcut-bar-on-at-first]")
    func barIsOnAtFirst() async throws {
        let unsaved = ClientProductivityConfiguration(toolbarDefaults: nil)
        #expect(ClientProductivityState(from: unsaved).isShortcutBarVisible)
        try await withDefaults { defaults in
            let configuration = ClientProductivityConfiguration(toolbarDefaults: defaults)
            #expect(ClientProductivityState(from: configuration).isShortcutBarVisible)
            for isOn in [false, true] {
                defaults.set(isOn, forKey: ClientProductivityState.shortcutBarKey)
                #expect(ClientProductivityState(from: configuration).isShortcutBarVisible == isOn)
            }
        }
        try await withDefaults { defaults in
            let first = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
            #expect(first.store.isShortcutBarVisible)
            first.store.toggleShortcutBar()
            #expect(!first.store.isShortcutBarVisible)
            await first.store.disconnect(reason: "test")
            let next = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
            #expect(!next.store.isShortcutBarVisible)
            await next.store.disconnect(reason: "test complete")
        }
    }

    @Test("Copy is the first key, and Passwords only while a password field asks [control:shortcut-bar-first-key]")
    func copyIsTheFirstKey() async throws {
        try await withPhone { phone in
            #expect(phone.store.canOpenManualPasswordInput)
            let words = try await words(in: phone.store)
            let copy = try #require(words.range(of: "Copy"), "\(words)")
            let passwords = try #require(words.range(of: "Passwords"), "\(words)")
            #expect(copy.lowerBound < passwords.lowerBound, "\(words)")

            phone.store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, isPassword: true, cursor: nil))
            #expect(phone.store.isAutoPasswordInputWanted)
            let asking = try await self.words(in: phone.store)
            let first = try #require(asking.range(of: "Passwords"), "\(asking)")
            let next = try #require(asking.range(of: "Copy"), "\(asking)")
            #expect(first.lowerBound < next.lowerBound, "\(asking)")
        }
    }

    private func words(in store: WorkspaceStore) async throws -> String {
        let bar = ShortcutBarView(store: store, height: 36).frame(width: 1000, height: 48)
        return try await recognizeRenderedLines(in: bar, size: CGSize(width: 1000, height: 120), style: .light)
            .sorted { $0.midX < $1.midX }.map(\.text).joined(separator: " ")
    }

    @Test("The editor stays with its app, and the Mac gets no key [control:shortcut-editor-over-session]")
    func editorOverASessionSendsNothing() async throws {
        try await withMountedPhone { phone, root, lock in
            let safari = try FrontmostAppBundleID("com.apple.Safari")
            phone.store.handleIncomingFrontmostApp(safari)
            phone.store.openShortcutEditor()
            try await waitForClientCondition(timeout: .seconds(8), label: "the editor") {
                root.presentedViewController != nil && phone.store.isModalPresented
            }
            try phone.store.handleIncomingFrontmostApp(FrontmostAppBundleID("com.apple.finder"))
            #expect(phone.store.productivity.shortcutEditor?.app == safari)
            await phone.store.press(.own(Self.jump), in: .otherApps)
            #expect(await phone.transport.sentSurfaceInputs.isEmpty)
            phone.store.closeShortcutEditor()
            try await waitForClientCondition(timeout: .seconds(8), label: "the keys") {
                phone.store.isWorkspaceFocused
            }
            await phone.store.press(.own(Self.jump), in: .otherApps)
            try await waitForClientCondition(label: "one shortcut") {
                await phone.transport.sentSurfaceInputs.count == 2
            }

            phone.store.openShortcutEditor()
            lock.enableLock()
            await phone.store.handleScenePhaseChange(.background)
            #expect(phone.store.productivity.shortcutEditor == nil)
        }
    }

    @Test(
        "An editor gets only the first app of the Mac and closes with the Session [control:shortcut-editor-first-app]"
    )
    func editorGetsTheFirstApp() async throws {
        try await withPhone { phone in
            phone.store.openShortcutEditor()
            let opened = try #require(phone.store.productivity.shortcutEditor)
            #expect(opened.app == nil)
            let safari = try FrontmostAppBundleID("com.apple.Safari")
            phone.store.handleIncomingFrontmostApp(safari)
            #expect(phone.store.productivity.shortcutEditor?.app == safari)
            #expect(phone.store.productivity.shortcutEditor?.id == opened.id)

            phone.store.closeShortcutEditor()
            phone.store.handleIncomingFrontmostApp(nil)
            phone.store.openShortcutEditor()
            phone.store.handleIncomingFrontmostApp(safari)
            #expect(phone.store.productivity.shortcutEditor?.app == nil)

            await phone.store.disconnect(reason: "test complete")
            #expect(phone.store.productivity.shortcutEditor == nil)
        }
    }

    @Test("In landscape, the name field and Save Key keep their width [control:shortcut-recorder-landscape]")
    func recorderKeepsItsFieldsInLandscape() async throws {
        try await withPhone { phone in
            let view = ShortcutEditorSheetView(store: phone.store, app: nil, page: .edit(Self.jump))
                .environment(\.verticalSizeClass, .compact)
            let lines = try await recognizeRenderedLines(
                in: view, size: CGSize(width: 667, height: 375), style: .light
            ).map(\.text)
            #expect(lines.contains { $0.contains("Save Key") }, "\(lines)")
            #expect(lines.contains { $0.contains("Jump") }, "\(lines)")
        }
    }

    @Test("A launch from a widget closes the editor [control:shortcut-editor-surface-launch]")
    func surfaceLaunchClosesTheEditor() async throws {
        try await withMountedPhone { phone, root, _ in
            phone.store.openShortcutEditor()
            try await waitForClientCondition(timeout: .seconds(8), label: "the editor") {
                root.presentedViewController != nil
            }
            phone.store.triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false)
            try await waitForClientCondition(timeout: .seconds(8), label: "no editor") {
                root.presentedViewController == nil && phone.store.productivity.shortcutEditor == nil
            }
        }
    }

    @Test("A pin in Commands goes to the list of its app and shows the bar [control:shortcut-pin-one-list]")
    func pinGoesToItsApp() async throws {
        try await withPhone { phone in
            let (safari, finder) = try (
                FrontmostAppBundleID("com.apple.Safari"), FrontmostAppBundleID("com.apple.finder")
            )
            let command = try MenuCommandName(app: finder, path: ["Go", "Home"])
            phone.store.handleIncomingFrontmostApp(safari)
            phone.store.setKept(true, command)
            #expect(phone.store.isKept(command))
            #expect(phone.store.isShortcutBarVisible)
            #expect(!phone.store.shortcutKeys.keys(in: .app(safari)).contains(.command(command)))
            #expect(phone.store.shortcutKeys.keys(in: .app(finder)).first == .command(command))
            phone.store.setKept(false, command)
            #expect(!phone.store.isKept(command))
        }
    }

    @Test("An older Mac shows no menu command in the bar, and the key stays saved [control:shortcut-bar-older-mac]")
    func olderMacHidesMenuCommands() async throws {
        try await withPhone { phone in
            let finder = try FrontmostAppBundleID("com.apple.finder")
            let command = try MenuCommandName(app: finder, path: ["Go", "Home"])
            phone.store.handleIncomingFrontmostApp(finder)
            phone.store.setKept(true, command)
            #expect(phone.store.shownShortcutKeys.contains(.command(command)) == phone.store.isMenuSearchKnownToMac)
            phone.store.sessionStateMachine = SessionStateMachine(role: .client, requiresNegotiation: true)
            #expect(!phone.store.shownShortcutKeys.contains(.command(command)))
            #expect(phone.store.isKept(command))
        }
    }

    @Test("The editor shows each key with its signs, and the recorder shows the chord [control:shortcut-editor-shown]")
    func editorShowsTheKeys() async throws {
        try await withPhone { phone in
            let safari = try FrontmostAppBundleID("com.apple.Safari")
            phone.store.saveOwnShortcut(Self.jump, replacing: nil, in: .app(safari))
            let editor = try await recognizeRenderedLines(
                in: ShortcutEditorSheetView(store: phone.store, app: safari), style: .light
            ).map(\.text).joined(separator: " ")
            #expect(editor.contains("Jump"), "\(editor)")
            #expect(editor.contains("New Shortcut"), "\(editor)")
            let recorder = try await recognizeRenderedLines(
                in: ShortcutEditorSheetView(store: phone.store, app: safari, page: .edit(Self.jump)), style: .dark
            ).map(\.text).joined(separator: " ")
            #expect(recorder.contains("Save Key"), "\(recorder)")
        }
    }

    @Test("Only the list of one app names the pin of Commands [control:shortcut-editor-pin-sentence]")
    func onlyTheListOfOneAppNamesThePin() async throws {
        try await withPhone { phone in
            let safari = try FrontmostAppBundleID("com.apple.Safari")
            #expect(phone.store.isMenuSearchKnownToMac)
            #expect(try await isPinNamed(in: phone.store, app: safari))
            #expect(try await !isPinNamed(in: phone.store, app: nil))
            phone.store.sessionStateMachine = SessionStateMachine(role: .client, requiresNegotiation: true)
            #expect(try await !isPinNamed(in: phone.store, app: safari))
        }
    }

    private func isPinNamed(in store: WorkspaceStore, app: FrontmostAppBundleID?) async throws -> Bool {
        let text = try await recognizeRenderedLines(
            in: ShortcutEditorSheetView(store: store, app: app), size: CGSize(width: 390, height: 1400), style: .light
        ).map(\.text).joined(separator: " ")
        #expect(text.contains("Get Info"), "\(text)")
        return text.contains("menu command")
    }

    private func withMountedPhone(
        _ body: @MainActor (DisplayFocusClientFixture, UIViewController, FaceIDLockController) async throws -> Void
    ) async throws {
        try await withDefaults { defaults in
            let lock = FaceIDLockController(
                authPort: FixedBiometryFixturePort(biometry: .faceID),
                preferences: InMemoryClientPreferenceBackend()
            )
            let phone = try await makeDisplayFocusClientFixture(
                productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults),
                lock: lock
            )
            try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
                let root = UIHostingController(
                    rootView: WorkspaceRootView(store: phone.store, observesHardwareInput: false)
                )
                window.rootViewController = root
                window.makeKeyAndVisible()
                try await waitForClientCondition(label: "the first layout") { phone.store.deviceDisplay.fit != nil }
                try await body(phone, root, lock)
            }
            await phone.store.disconnect(reason: "test complete")
        }
    }

    @MainActor
    private struct Phone {
        let store: WorkspaceStore
        let transport: GatedOrderTransport

        func keys() async -> [InputEvent] {
            await store.sendQueueTail?.value
            return await transport.sentInputEvents
        }
    }

    private func withPhone(_ body: @MainActor (Phone) async throws -> Void) async throws {
        try await withDefaults { defaults in
            let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults)
            try await body(Phone(store: fixture.store, transport: fixture.transport))
            await fixture.store.disconnect(reason: "test complete")
        }
    }

    private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
        let suite = "vetro.test.shortcut-session.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(defaults)
    }
}
