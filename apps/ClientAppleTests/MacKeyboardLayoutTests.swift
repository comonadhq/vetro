import CoreProtocol
import Testing
@testable import VetroClient

@Suite("Mac Keyboard Layout")
struct MacKeyboardLayoutTests {
    private struct NamedLayout {
        let name: String
        let page: MacKeyboardView.Page
        let rows: [MacKeyboardView.Row]

        var keys: [MacKeyboardView.Key] {
            rows.flatMap(\.keys)
        }

        var caps: [MacKeyboardView.KeyCap] {
            keys.compactMap(\.cap)
        }
    }

    private static let hardwareUsageByLabel: [String: UInt16] = {
        var usages: [String: UInt16] = [
            "0": 0x27, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34,
            "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38, "Esc": 0x29, "⏎": 0x28, "⌫": 0x2A, "⇥": 0x2B,
            "Space": 0x2C, "→": 0x4F, "←": 0x50, "↓": 0x51, "↑": 0x52
        ]
        for (offset, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() {
            usages[String(letter)] = 0x04 + UInt16(offset)
        }
        for digit in 1 ... 9 {
            usages[String(digit)] = 0x1D + UInt16(digit)
        }
        for number in 1 ... 12 {
            usages["F\(number)"] = 0x39 + UInt16(number)
        }
        return usages
    }()

    private static let shiftedBaseByLabel: [String: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "~": "`", "<": ",", ">": ".",
        "?": "/"
    ]

    private static var everyLayout: [NamedLayout] {
        MacKeyboardView.Page.allCases.flatMap { page in
            MacKeyboardView.FunctionRow.allCases.flatMap { functionRow in
                MacKeyboardView.WidthClass.allCases.map { width in
                    NamedLayout(
                        name: "\(page) page, \(functionRow) row, \(width) width",
                        page: page,
                        rows: MacKeyboardView.layout(page: page, functionRow: functionRow, width: width)
                    )
                }
            }
        }
    }

    @Test(
        "No two keys on a page share a keycode, outside the paired modifiers [control:keyboard-unique-keycodes]"
    )
    func keysOnEachPageSendDistinctKeycodes() {
        for layout in Self.everyLayout {
            let sharedKeycodes = Dictionary(grouping: layout.caps, by: \.scancode).filter { $0.value.count > 1 }
            #expect(sharedKeycodes.isEmpty, "\(layout.name) shares \(sharedKeycodes.values.map { $0.map(\.label) })")

            let modifierKeys = layout.keys.compactMap(\.modifierKey)
            let repeatedModifierSides = Dictionary(grouping: modifierKeys) { "\($0.modifier.rawValue)-\($0.side)" }
                .filter { $0.value.count > 1 }
            #expect(repeatedModifierSides.isEmpty, "\(layout.name) repeats a modifier on one side")

            let systemActions = layout.keys.compactMap(\.systemAction)
            #expect(Set(systemActions).count == systemActions.count, "\(layout.name) repeats a system action")

            if layout.page == .letters {
                let labels = Set(layout.caps.map(\.label))
                #expect(
                    labels.isSuperset(of: "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890".map(String.init)),
                    "\(layout.name)"
                )
            }
        }
    }

    @Test("The four arrow keys send 0x7B to 0x7E on each page and width [control:keyboard-arrow-keycodes]")
    func arrowKeysSendMacArrowKeycodes() {
        for layout in Self.everyLayout {
            let arrows = layout.caps.filter { ["←", "→", "↓", "↑"].contains($0.label) }
            let keycodes = Dictionary(uniqueKeysWithValues: arrows.map { ($0.label, $0.scancode) })
            #expect(keycodes == ["←": 0x7B, "→": 0x7C, "↓": 0x7D, "↑": 0x7E], "\(layout.name)")
            #expect(arrows.allSatisfy { $0.extraModifiers.isEmpty }, "\(layout.name)")
        }
    }

    @Test("Each character key sends the keycode that a hardware keyboard sends for the same character")
    func characterKeysMatchHardwareKeyboardKeycodes() throws {
        var coveredLabels: Set<String> = []
        for layout in Self.everyLayout {
            for cap in layout.caps {
                coveredLabels.insert(cap.label)
                if let usage = Self.hardwareUsageByLabel[cap.label] {
                    #expect(cap.scancode == MacKeycodeMap.macVirtualKey(forHIDUsage: usage), "\(cap.label)")
                    #expect(cap.extraModifiers.isEmpty, "\(cap.label)")
                } else {
                    let base = try #require(Self.shiftedBaseByLabel[cap.label], "\(cap.label) has no hardware key")
                    let usage = try #require(Self.hardwareUsageByLabel[base])
                    #expect(cap.scancode == MacKeycodeMap.macVirtualKey(forHIDUsage: usage), "\(cap.label)")
                    #expect(cap.extraModifiers == [.shift], "\(cap.label)")
                }
            }
        }
        let expectedLabels = Set(Self.hardwareUsageByLabel.keys).union(Self.shiftedBaseByLabel.keys)
        #expect(
            expectedLabels.subtracting(coveredLabels).isEmpty,
            "missing \(expectedLabels.subtracting(coveredLabels))"
        )
    }

    @Test("After a page change, a latched Shift and Command reach the next key, also an arrow on a symbol page")
    func pageChangeKeepsTheLatchedShiftForAnArrow() throws {
        struct PageCase {
            let page: MacKeyboardView.Page
            let label: String
            let sent: KeyModifiers
        }
        let cases = [
            PageCase(page: .symbols, label: "→", sent: [.shift, .command]),
            PageCase(page: .shiftedSymbols, label: "→", sent: [.shift, .command]),
            PageCase(page: .letters, label: "A", sent: [.shift, .command])
        ]
        for width in MacKeyboardView.WidthClass.allCases {
            for pageCase in cases {
                var forwarder = PhysicalKeyboardForwarder()
                forwarder.toggleOnScreenModifier(.shift)
                forwarder.toggleOnScreenModifier(.command)
                forwarder.limitOnScreenModifiers(
                    to: MacKeyboardView.shownModifiers(page: pageCase.page, functionRow: .systemActions, width: width)
                )
                let rows = MacKeyboardView.layout(page: pageCase.page, functionRow: .systemActions, width: width)
                let cap = try #require(rows.flatMap(\.keys).compactMap(\.cap).first { $0.label == pageCase.label })
                let events = forwarder.tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers)
                #expect(
                    events.first == .key(scancode: cap.scancode, isDown: true, modifiers: pageCase.sent),
                    "\(pageCase.label) on the \(pageCase.page) page, \(width) width"
                )
            }
        }
    }

    @Test("The function row switches between Esc with the 5 system actions, and Esc with F1 to F12")
    func functionRowSwitchesBetweenSystemActionsAndFunctionKeys() throws {
        for width in MacKeyboardView.WidthClass.allCases {
            let systemRow = try #require(
                MacKeyboardView.layout(page: .letters, functionRow: .systemActions, width: width).first
            )
            #expect(systemRow.keys.first?.role == .functionRowToggle)
            #expect(systemRow.keys.compactMap(\.cap).map(\.label) == ["Esc"])
            #expect(
                systemRow.keys.compactMap(\.systemAction)
                    == [.spotlight, .missionControl, .spaceLeft, .spaceRight, .appSwitcher]
            )

            let functionKeyRow = try #require(
                MacKeyboardView.layout(page: .letters, functionRow: .functionKeys, width: width).first
            )
            #expect(functionKeyRow.keys.first?.role == .functionRowToggle)
            #expect(functionKeyRow.keys.compactMap(\.cap).map(\.label) == ["Esc"] + (1 ... 12).map { "F\($0)" })
            #expect(functionKeyRow.keys.compactMap(\.systemAction).isEmpty)
        }
    }
}
