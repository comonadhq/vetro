import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Keys of the Shortcut Bar")
struct ShortcutBarKeysTests {
    private static let safari = "com.apple.Safari"
    private static let editor = "com.example.editor"

    private func app(_ name: String) throws -> FrontmostAppBundleID {
        try FrontmostAppBundleID(name)
    }

    private func own(_ name: String = "Top", _ scancode: UInt16 = 0x7E) -> ShortcutBarKey {
        .own(OwnShortcut(name: name, keyStroke: ShortcutKeyStroke(scancode: scancode, modifiers: [.command])))
    }

    @Test("An app shows its own list, its default keys or the general keys [control:shortcut-keys-for-app]")
    func keysForAnApp() throws {
        var keys = ShortcutBarKeys()
        let (safari, editor) = try (app(Self.safari), app(Self.editor))
        #expect(keys.scope(for: safari) == .app(safari))
        #expect(keys.keys(in: .app(safari)) == ShortcutPreset.browser.actions.map(ShortcutBarKey.preset))
        #expect(keys.scope(for: editor) == .otherApps)
        #expect(keys.scope(for: nil) == .otherApps)
        #expect(keys.keys(in: .otherApps) == ShortcutPreset.universal.actions.map(ShortcutBarKey.preset))

        keys.add(own(), to: .otherApps)
        #expect(keys.keys(in: .app(editor)).first == own())
        #expect(keys.keys(in: .app(safari)).first != own())
        keys.add(own("Own"), to: .app(editor))
        #expect(keys.scope(for: editor) == .app(editor))
        #expect(keys.keys(in: .app(editor)).prefix(2) == [own("Own"), own()])
    }

    @Test("A change goes to one list only, and a key is there one time [control:shortcut-keys-edit]")
    func changesOfOneList() throws {
        var keys = ShortcutBarKeys()
        let safari = try ShortcutScope.app(app(Self.safari))
        keys.add(own(), to: safari)
        keys.add(.preset(.reload), to: safari)
        #expect(keys.keys(in: safari) == [.preset(.reload), own()] + [.addressBar, .newTab, .closeTab, .find].map {
            .preset($0)
        })
        keys.replace(own(), with: own("Down", 0x7D), in: safari)
        #expect(keys.keys(in: safari)[1] == own("Down", 0x7D))
        keys.move(own("Down", 0x7D), by: -1, in: safari)
        #expect(keys.keys(in: safari).first == own("Down", 0x7D))
        for key in keys.keys(in: safari) {
            keys.remove(key, from: safari)
        }
        #expect(keys.keys(in: safari).isEmpty)
        #expect(keys.keys(in: .otherApps) == ShortcutPreset.universal.actions.map(ShortcutBarKey.preset))
    }

    @Test("A move that changes nothing makes no own list [control:shortcut-keys-no-change]")
    func moveInPlaceChangesNothing() throws {
        var keys = ShortcutBarKeys()
        let safari = try ShortcutScope.app(app(Self.safari))
        keys.move(.preset(.addressBar), by: -3, in: safari)
        keys.move(.preset(.find), by: 2, in: safari)
        keys.move(own(), by: 1, in: safari)
        keys.remove(own(), from: safari)
        #expect(keys == ShortcutBarKeys())
    }

    @Test("A reset brings the correct default keys back [control:shortcut-keys-reset]")
    func resetBringsTheDefaults() throws {
        var keys = ShortcutBarKeys()
        let scopes = try [ShortcutScope.app(app(Self.safari)), .app(app(Self.editor)), .otherApps]
        for scope in scopes {
            keys.add(own(), to: scope)
            #expect(keys.hasOwnKeys(in: scope))
        }
        for scope in scopes {
            keys.reset(scope)
        }
        #expect(keys == ShortcutBarKeys())
    }

    @Test("Each kind of key and an empty list return for their Mac only [control:shortcut-keys-saved]")
    func keysReturn() throws {
        try withDefaults { defaults in
            var keys = ShortcutBarKeys()
            let editor = try app(Self.editor)
            try keys.add(.command(MenuCommandName(app: editor, path: ["File", "Save"])), to: .app(editor))
            keys.add(own("", 0x24), to: .app(editor))
            for key in keys.keys(in: .otherApps) {
                keys.remove(key, from: .otherApps)
            }
            keys.save(hostKey: "mac", to: defaults)
            #expect(ShortcutBarKeys.load(hostKey: "mac", from: defaults) == keys)
            #expect(ShortcutBarKeys.load(hostKey: "mac", from: defaults).keys(in: .otherApps).isEmpty)
            #expect(ShortcutBarKeys.load(hostKey: "other mac", from: defaults) == ShortcutBarKeys())
            ShortcutBarKeys.remove(hostKey: "mac", from: defaults)
            #expect(ShortcutBarKeys.load(hostKey: "mac", from: defaults) == ShortcutBarKeys())
        }
    }

    @Test("Old pins move one time, before the keys of their app [control:shortcut-keys-from-pins]")
    func oldPinsMoveOneTime() throws {
        try withDefaults { defaults in
            let oldKey = "uk.co.comonad.vetro.client.keptMenuCommands.mac"
            defaults.set([[Self.safari, "File", "Save"], ["", "x"], [Self.safari, "View", "Zoom In"]], forKey: oldKey)
            let safari = try app(Self.safari)
            var keys = ShortcutBarKeys.load(hostKey: "mac", from: defaults)
            let pins = try [["File", "Save"], ["View", "Zoom In"]].map {
                try ShortcutBarKey.command(MenuCommandName(app: safari, path: $0))
            }
            #expect(keys.keys(in: .app(safari)) == pins + ShortcutPreset.browser.actions.map(ShortcutBarKey.preset))
            #expect(defaults.object(forKey: oldKey) == nil)
            keys.remove(pins[0], from: .app(safari))
            keys.save(hostKey: "mac", to: defaults)
            #expect(!ShortcutBarKeys.load(hostKey: "mac", from: defaults).keys(in: .app(safari)).contains(pins[0]))
        }
    }

    @Test("One damaged entry drops out alone [control:shortcut-keys-damaged-entry]")
    func damagedEntryDropsOut() throws {
        try withDefaults { defaults in
            var keys = ShortcutBarKeys()
            keys.add(own(), to: .otherApps)
            keys.save(hostKey: "mac", to: defaults)
            let key = "uk.co.comonad.vetro.client.shortcutBarKeys.mac"
            var saved = try #require(defaults.dictionary(forKey: key))
            let good = try #require(saved["*"] as? [[String]])
            let bad: [Any] = [["own", "x", "999", "8"], ["preset", "later"], 7, [], ["own", "x"], ["command", "", "y"]]
            saved["*"] = bad + good
            saved[""] = good
            defaults.set(saved, forKey: key)
            #expect(ShortcutBarKeys.load(hostKey: "mac", from: defaults) == keys)
        }
    }

    @Test("The screen keys record a chord, and keys with no code stay off [control:shortcut-recording-screen-keys]")
    func screenKeysRecordAChord() throws {
        let keys = MacKeyboardView.Layer.allLayers.flatMap {
            MacKeyboardView.layout(.block, layer: $0).flatMap(\.rows).flatMap(\.self)
        }
        func role(_ id: String) throws -> MacKeyboardView.Role {
            try #require(keys.first { $0.id == id }?.role, "\(id)")
        }
        var recording = ShortcutRecording()
        try recording.press(role("modifier-8-left"))
        #expect(recording.keyStroke == nil)
        try recording.press(role("a"))
        try recording.press(role("up"))
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x7E, modifiers: [.command]))
        try recording.press(role("modifier-8-left"))
        try recording.press(role("?"))
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x2C, modifiers: [.shift]))
        let caps = keys.compactMap(\.cap).filter { $0.scancode == 0x2C }
        #expect(caps.filter(recording.isChosen).map(\.id) == ["?"])
        try recording.press(role("a"))
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x00, modifiers: []))
        try recording.press(role("?"))
        recording.press(.modifier(.shift))
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x2C, modifiers: []))
        for key in keys where !ShortcutRecording.canRecord(key.role) {
            let before = recording
            recording.press(key.role)
            #expect(recording == before)
        }
        for key in keys {
            if let cap = key.cap {
                #expect(ShortcutKeyStroke(scancode: cap.scancode, modifiers: []).shown != nil, "\(key.id)")
            }
        }
    }

    @Test(
        "A hardware chord sets the shortcut, and a modifier alone does nothing [control:shortcut-recording-hardware]"
    )
    func hardwareChord() {
        var recording = ShortcutRecording(ShortcutKeyStroke(scancode: 0x7E, modifiers: [.option]))
        let refused = [UInt16(0xE3), 0x39, 0x9999].map { recording.pressHardware(hidUsage: $0, modifiers: [.command]) }
        #expect(refused == [false, false, false])
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x7E, modifiers: [.option]))
        let isTaken = recording.pressHardware(hidUsage: 0x04, modifiers: [.command, .shift, .capsLock])
        #expect(isTaken)
        #expect(recording.keyStroke == ShortcutKeyStroke(scancode: 0x00, modifiers: [.command, .shift]))
    }

    @Test("A hardware key of another layout records its own sign [control:shortcut-recording-layout]")
    func hardwareKeyRecordsItsSign() {
        func stroke(_ usage: UInt16, _ characters: String, _ modifiers: KeyModifiers) -> ShortcutKeyStroke? {
            var recording = ShortcutRecording()
            let isTaken = recording.pressHardware(hidUsage: usage, characters: characters, modifiers: modifiers)
            #expect(isTaken)
            return recording.keyStroke
        }
        func drawn(_ scancode: UInt16, _ modifiers: KeyModifiers) -> ShortcutKeyStroke {
            ShortcutKeyStroke(scancode: scancode, modifiers: modifiers)
        }
        #expect(stroke(0x14, "a", .command) == drawn(0x00, .command))
        #expect(stroke(0x1D, "w", [.command, .shift]) == drawn(0x0D, [.command, .shift]))
        #expect(stroke(0x10, ",", .command) == drawn(0x2B, .command))
        #expect(stroke(0x37, ":", .command) == drawn(0x29, [.command, .shift]))
        #expect(stroke(0x1E, "&", .command) == drawn(0x12, .command))
        #expect(stroke(0x33, "ö", .command) == drawn(0x29, .command))
        #expect(stroke(0x52, "UIKeyInputUpArrow", .command) == drawn(0x7E, .command))
        #expect(stroke(0x38, "/", [.command, .shift]) == drawn(0x2C, [.command, .shift]))
    }

    @Test("Shift and a mark record the sign that the person pressed [control:shortcut-recording-shifted-mark]")
    func hardwareShiftRecordsTheSecondMark() {
        let chord: KeyModifiers = [.command, .shift]
        let french = hardwareStroke(0x10, ",", shifted: "?", chord)
        #expect(french == ShortcutKeyStroke(scancode: 0x2C, modifiers: chord))
        #expect(french?.shown?.legend == "⇧⌘/")
        let semicolon = hardwareStroke(0x36, ",", shifted: ";", chord)
        #expect(semicolon == ShortcutKeyStroke(scancode: 0x29, modifiers: .command))
        #expect(semicolon?.shown?.legend == "⌘;")
        let colon = hardwareStroke(0x37, ".", shifted: ":", chord)
        #expect(colon == ShortcutKeyStroke(scancode: 0x29, modifiers: chord))
        #expect(colon?.shown?.legend == "⇧⌘;")
        #expect(hardwareStroke(0x38, "/", shifted: "?", chord) == french)
        #expect(hardwareStroke(0x36, ",", shifted: ";", .command)?.shown?.legend == "⌘,")
    }

    @Test("Shift stays when the second sign is no mark of its own [control:shortcut-recording-shift-stays]")
    func hardwareShiftStays() {
        let chord: KeyModifiers = [.command, .shift]
        let rows: [(String, ShortcutKeyStroke?)] = [
            ("⇧⌘/", hardwareStroke(0x38, "/", shifted: "/", chord)),
            ("⇧⌘[", hardwareStroke(0x2F, "х", shifted: "[", chord)),
            ("⇧⌘'", hardwareStroke(0x14, "'", shifted: "'", chord)),
            ("⇧⌘'", hardwareStroke(0x14, "'", shifted: "q", chord)),
            ("⇧⌘.", hardwareStroke(0x2E, ".", shifted: "V", chord)),
            ("⇧⌘A", hardwareStroke(0x14, "a", shifted: "A", chord)),
            ("⌃⇧M", hardwareStroke(0x10, "m", shifted: "?", [.control, .shift])),
            ("⇧⌘;", hardwareStroke(0x33, "ö", shifted: "Ö", chord)),
            ("⇧⌘4", hardwareStroke(0x21, "'", shifted: "4", chord)),
            ("⇧⌘7", hardwareStroke(0x24, "7", shifted: "/", chord)),
            ("⇧⌘Space", hardwareStroke(0x2C, " ", shifted: " ", chord)),
            ("⌥⇧⌘'", hardwareStroke(0x31, "'", shifted: "}", chord.union(.option)))
        ]
        for (legend, stroke) in rows {
            #expect(stroke?.shown?.legend == legend)
        }
    }

    @Test("The signs of a shortcut are the signs of the preset table [control:shortcut-legend]")
    func signsEqualThePresets() {
        for preset in ShortcutPreset.allCases {
            for binding in preset.bindings {
                #expect(binding.keyStroke.shown?.legend == binding.keyLegend, "\(binding.title)")
            }
        }
        let escape = ShortcutKeyStroke(scancode: MacKeycodeMap.escape, modifiers: [.option, .command])
        #expect(escape.shown?.legend == "⌥⌘⎋")
        #expect(ShortcutKeyStroke(scancode: 0x73, modifiers: [.command]).shown?.spokenName == "Command Home Key")
    }

    private func hardwareStroke(
        _ usage: UInt16,
        _ characters: String,
        shifted: String,
        _ modifiers: KeyModifiers
    ) -> ShortcutKeyStroke? {
        var recording = ShortcutRecording()
        let isTaken = recording.pressHardware(
            hidUsage: usage, characters: characters, shiftedCharacters: shifted, modifiers: modifiers
        )
        #expect(isTaken)
        return recording.keyStroke
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "vetro.test.shortcut-keys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }
}

private extension MacKeyboardView.Layer {
    static let allLayers: [Self] = [.base, .function]
}
