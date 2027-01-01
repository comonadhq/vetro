#if os(macOS)
    import CoreProtocol
    import Foundation
    import Testing
    @testable import InputEngine

    private let latinLayouts = [
        "US", "British", "French", "French-PC", "Belgian", "German", "SwissGerman", "Italian", "Italian-Pro",
        "Spanish-ISO", "Portuguese", "USInternational-PC", "Turkish-QWERTY", "Dvorak", "DVORAK-QWERTYCMD"
    ]
    private let layouts = latinLayouts + ["Russian", "RussianWin", "Greek"]
    private let drawnKeys: [(UInt16, KeyModifiers)] = USKeyLabel.scancodes.flatMap { scancode in
        [KeyModifiers(), .shift].map { (scancode, $0) }
    }

    @MainActor
    @Suite("The Drawn Keys on the Layout of the Mac")
    struct MacKeyLayoutTests {
        @Test("The US layout types each label at its own position [control:key-label-table]")
        func labelsAreTheSignsOfTheUSLayout() throws {
            let mac = try SystemLayout("US")
            #expect(USKeyLabel.scancodes.count == 47)
            for scancode in USKeyLabel.scancodes {
                let label = try #require(USKeyLabel(scancode: scancode))
                #expect(mac.sign(of: scancode, with: []) == String(label.plain))
                #expect(mac.sign(of: scancode, with: .shift) == String(label.shifted))
            }
            for scancode in [0x24, 0x30, 0x31, 0x33, 0x35, 0x38, 0x7A, 0x7E] as [UInt16] {
                #expect(USKeyLabel(scancode: scancode) == nil)
            }
        }

        @Test(
            "Each drawn letter, digit and mark types its label, and no key stays down [control:drawn-key-types-label]",
            arguments: latinLayouts
        )
        func drawnKeysTypeTheirLabel(name: String) throws {
            let mac = try SystemLayout(name)
            for (scancode, modifiers) in drawnKeys {
                let label = try #require(USKeyLabel(scancode: scancode))
                let sign = String(modifiers.contains(.shift) ? label.shifted : label.plain)
                let actions = Self.tap(scancode, with: modifiers, on: mac.keys)
                #expect(mac.text(of: actions) == sign, "\(sign) on \(name)")
            }
        }

        @Test(
            "Command and a drawn letter give that letter on each layout [control:drawn-shortcut-letter]",
            arguments: layouts
        )
        func shortcutsKeepTheirLetter(name: String) throws {
            let mac = try SystemLayout(name)
            let letters = USKeyLabel.scancodes.filter { USKeyLabel(scancode: $0)?.isLetter == true }
            #expect(letters.count == 26)
            for scancode in letters {
                let letter = try String(#require(USKeyLabel(scancode: scancode)).plain)
                for modifiers in [.command, [.command, .shift], [.command, .option]] as [KeyModifiers] {
                    let press = mac.keys.press(ofLabel: scancode, with: modifiers)
                    #expect(mac.sign(of: press.scancode, with: .command) == letter, "\(letter) on \(name)")
                    #expect(press.modifiers == modifiers, "\(letter) on \(name)")
                }
                let control = mac.keys.press(ofLabel: scancode, with: .control)
                let isOnCommandKeys = mac.sign(of: control.scancode, with: .command) == letter
                #expect(isOnCommandKeys || mac.sign(of: control.scancode, with: []) == letter, "\(letter) on \(name)")
            }
        }

        @Test(
            "The content zoom gives + or = and then - on each layout [control:content-zoom-layout]",
            arguments: layouts
        )
        func contentZoomGivesPlusAndMinus(name: String) throws {
            let mac = try SystemLayout(name)
            for (delta, signs) in [(0.2, ["+", "="]), (-0.2, ["-"])] {
                var tracker = HeldInputTracker()
                let actions = tracker.translateContentZoomKeySteps(
                    phase: .changed, magnificationDelta: delta, layout: mac.keys
                )
                #expect(actions.count == 3)
                guard case let .key(scancode, isDown: true, modifiers) = actions.first else {
                    Issue.record("no key press")
                    return
                }
                #expect(modifiers.contains(.command))
                let sign = mac.sign(of: scancode, with: modifiers.subtracting(.command))
                let commandSign = mac.sign(of: scancode, with: .command)
                #expect(signs.contains(sign) || signs.contains(commandSign), "\(sign) on \(name)")
                #expect(actions[1] == .key(scancode: scancode, isDown: false, modifiers: modifiers))
                #expect(actions[2] == .modifierFlags([]))
            }
        }

        @Test("A shortcut keeps its digits and its second marks [control:drawn-shortcut-marks]")
        func shortcutsWithShift() throws {
            let french = try SystemLayout("French").keys
            let german = try SystemLayout("German").keys
            func press(_ scancode: UInt16, _ modifiers: KeyModifiers) -> MacKeyPress {
                MacKeyPress(scancode: scancode, modifiers: modifiers)
            }
            #expect(french.press(ofLabel: 0x12, with: .command) == press(0x12, [.command, .shift]))
            #expect(french.press(ofLabel: 0x15, with: [.command, .shift]) == press(0x15, [.command, .shift]))
            #expect(french.press(ofLabel: 0x12, with: .control) == press(0x12, .control))
            #expect(french.press(ofLabel: 0x29, with: [.command, .shift]) == press(0x2F, .command))
            #expect(french.press(ofLabel: 0x32, with: [.command, .shift]) == press(0x2A, [.command, .shift]))
            #expect(german.press(ofLabel: 0x2C, with: [.command, .shift]) == press(0x1B, [.command, .shift]))
            #expect(german.press(ofLabel: 0x2C, with: .command) == press(0x1A, [.command, .shift]))
            #expect(german.press(ofLabel: 0x06, with: .command) == press(0x10, .command))
            #expect(german.press(ofLabel: 0x06, with: .option) == press(0x10, .option))
        }

        @Test("A recorded ⌘?, ⌘; and ⌘: press the keys of the person [control:recorded-mark-layout]")
        func recordedMarksPressTheirKeys() throws {
            let (french, german) = try (SystemLayout("French"), SystemLayout("German"))
            let chord: KeyModifiers = [.command, .shift]
            let question = french.keys.press(ofLabel: 0x2C, with: chord)
            #expect(question == MacKeyPress(scancode: 0x2E, modifiers: chord))
            #expect(french.sign(of: 0x2E, with: .shift) == "?")
            let semicolon = german.keys.press(ofLabel: 0x29, with: .command)
            #expect(semicolon == MacKeyPress(scancode: 0x2B, modifiers: chord))
            #expect(german.sign(of: 0x2B, with: .shift) == ";")
            let colon = german.keys.press(ofLabel: 0x29, with: chord)
            #expect(colon == MacKeyPress(scancode: 0x2F, modifiers: chord))
            #expect(german.sign(of: 0x2F, with: .shift) == ":")
        }

        @Test("On the US layout, each drawn key keeps its position and its modifiers [control:drawn-key-us]")
        func drawnKeysStayOnTheUSLayout() throws {
            let mac = try SystemLayout("US").keys
            for scancode in USKeyLabel.scancodes {
                for raw in UInt8(0) ... 0x1F {
                    let modifiers = KeyModifiers(rawValue: raw)
                    let position = MacKeyPress(scancode: scancode, modifiers: modifiers)
                    #expect(mac.press(ofLabel: scancode, with: modifiers) == position)
                    #expect(MacKeyLayout().press(ofLabel: scancode, with: modifiers) == position)
                }
            }
        }

        @Test(
            "A layout with no Latin letters keeps the positions of its own letters [control:drawn-key-own-alphabet]",
            arguments: ["Russian", "RussianWin", "Greek", "Ukrainian", "Hebrew", "Arabic"]
        )
        func otherAlphabetsKeepTheirPositions(name: String) throws {
            let mac = try SystemLayout(name)
            for (scancode, modifiers) in drawnKeys {
                let press = mac.keys.press(ofLabel: scancode, with: modifiers)
                #expect(press == MacKeyPress(scancode: scancode, modifiers: modifiers), "\(scancode) on \(name)")
            }
            if name == "Russian" {
                for scancode in USKeyLabel.scancodes {
                    guard let label = USKeyLabel(scancode: scancode), label.isDigit else { continue }
                    #expect(mac.text(of: Self.tap(scancode, with: [], on: mac.keys)) == String(label.plain))
                }
            }
        }

        private static func tap(
            _ scancode: UInt16,
            with modifiers: KeyModifiers,
            on layout: MacKeyLayout
        ) -> [InjectedHIDAction] {
            var tracker = HeldInputTracker()
            let actions = [(true, modifiers), (false, [])].flatMap { isDown, modifiers in
                tracker.translate(
                    .key(scancode: scancode, isDown: isDown, modifiers: modifiers, names: .usLabel),
                    mappedPoint: nil,
                    layout: layout
                )
            }
            #expect(!tracker.hasHeldInputs)
            #expect(keysLeftDown(by: actions).isEmpty)
            return actions
        }

        static func keysLeftDown(by actions: [InjectedHIDAction]) -> Set<UInt16> {
            actions.reduce(into: []) { held, action in
                guard case let .key(scancode, isDown, _) = action else { return }
                if isDown {
                    held.insert(scancode)
                } else {
                    held.remove(scancode)
                }
            }
        }
    }
#endif
