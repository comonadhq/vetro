import AppKit
import Carbon.HIToolbox
import CoreProtocol
import Foundation
import InputEngine
import Testing
@testable import VetroHost

@MainActor
func systemKeyLayout(_ name: String) throws -> MacKeyLayout {
    let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
    let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    let source = try #require(sources?.first, "\(name)")
    let property = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    return MacKeyLayout(layoutData: data, keyboardType: 40)
}

@MainActor
private final class HotKeys {
    private(set) var held: [DesktopShortcut.Key: UInt16] = [:]
    private(set) var changes = 0

    func owner(of own: DesktopShortcut.Key) -> DesktopShortcut.Register {
        { [self] key, scancode, _ in
            changes += 1
            held[own] = nil
            guard key != .off else { return true }
            guard !held.values.contains(scancode) else { return false }
            held[own] = scancode
            return true
        }
    }
}

@MainActor
@Suite("The keys of Ask on the layout of the Mac")
struct DesktopShortcutLayoutTests {
    @Test("Undo and the skill recorder keep their sign after a change of the layout [control:ask-key-layout]")
    func keysFollowTheLayout() throws {
        let (american, french) = try (systemKeyLayout("US"), systemKeyLayout("French"))
        let mac = makeRemoteSetupHost(hostTailnet: nil)
        mac.turnAsk(true)
        let (main, keys) = (HotKeys(), HotKeys())
        let shortcut = DesktopShortcut(
            defaults: nil,
            register: main.owner(of: .space),
            registerTyping: { _, _, _ in true },
            registerApproval: { _, _, _ in true },
            registerUndo: keys.owner(of: .undo),
            registerWatch: keys.owner(of: .watch)
        )
        shortcut.useLayout(american, on: mac)
        shortcut.select(.space, on: mac)
        shortcut.awaitUndo(true, on: mac)
        #expect(keys.held == [.undo: 0x06, .watch: 0x0D])

        for layout in [french, american, french] {
            shortcut.useLayout(layout, on: mac)
            #expect(keys.held == (layout == french ? [.undo: 0x0D, .watch: 0x06] : [.undo: 0x06, .watch: 0x0D]))
            #expect(shortcut.undoKey == .undo && shortcut.watchKey == .watch)
        }
        let changes = keys.changes
        shortcut.useLayout(french, on: mac)
        #expect(keys.changes == changes && main.changes == 1)

        shortcut.awaitUndo(false, on: mac)
        shortcut.useLayout(american, on: mac)
        #expect(keys.held == [.watch: 0x0D])
    }

    @Test("A new layout during a hold of the key for speaking closes the microphone [control:ask-key-layout-hold]")
    func newLayoutEndsTheHold() async throws {
        let suite = DesktopAskTests()
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.listening = .hold
        mac.ask.services.preferences.speech.openInput = { _ in FakeDictationBackend() }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.draft.clear()
            mac.ask.services.panel.close()
        }
        var press: (@MainActor () -> Void)?
        let shortcut = DesktopShortcut(
            defaults: nil,
            register: { _, _, action in
                press = action
                return true
            },
            registerTyping: { _, _, _ in true },
            registerApproval: { _, _, _ in true }
        )
        shortcut.select(.letter, on: mac)
        press?()
        try await suite.waitUntil { desktop.draft.phase == .listening }

        try shortcut.useLayout(systemKeyLayout("German"), on: mac)
        try await Task.sleep(for: .milliseconds(100))
        #expect(desktop.draft.phase == .listening)

        try shortcut.useLayout(systemKeyLayout("Dvorak"), on: mac)
        try await suite.waitUntil { !desktop.draft.isRecording }
    }

    @Test(
        "Each key of Ask is at its sign, and Vetro knows it as its own [control:ask-key-sign]",
        arguments: [("US", 0x06, 0x0D), ("French", 0x0D, 0x06), ("German", 0x10, 0x0D), ("Russian", 0x06, 0x0D)]
    )
    func keysAreAtTheirSign(name: String, undo: UInt16, watch: UInt16) throws {
        let layout = try systemKeyLayout(name)
        #expect(DesktopShortcut.Key.undo.scancode(on: layout) == undo)
        #expect(DesktopShortcut.Key.watch.scancode(on: layout) == watch)
        #expect(DesktopShortcut.Key.letter.scancode(on: layout) == 0x09)
        #expect(DesktopShortcut.isAskKey(undo, with: [.control, .option], on: layout))
        #expect(!DesktopShortcut.isAskKey(watch, with: [.control, .option], on: layout))
        #expect(!DesktopShortcut.isAskKey(undo, with: .control, on: layout))
        for key in [DesktopShortcut.Key.letter, .enter, .space] {
            #expect(DesktopShortcut.isAskKey(key.scancode(on: layout), with: [.control, .shift], on: layout))
        }
    }
}
