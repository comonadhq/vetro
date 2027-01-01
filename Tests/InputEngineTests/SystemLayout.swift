#if os(macOS)
    import Carbon.HIToolbox
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import InputEngine

    struct SystemLayout: Sendable {
        private static let ansiKeyboard: UInt32 = 40
        private static let space: UInt16 = 0x31

        private let data: Data

        @MainActor
        init(_ name: String) throws {
            let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
            let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
            let source = try #require(sources?.first, "\(name)")
            let property = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
            data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        }

        var keys: MacKeyLayout {
            MacKeyLayout(layoutData: data, keyboardType: Self.ansiKeyboard)
        }

        var signs: ASCIICapableLayoutMap {
            .fromUCKeyboardLayoutData(data, keyboardType: Self.ansiKeyboard)
        }

        func text(of reports: [KeyboardReportState?]) -> String {
            let scancodes = (UInt16(0) ..< 128).compactMap { scancode in
                KeyboardReport.hidUsage(forMacScancode: scancode).map { ($0, scancode) }
            }
            let positions = Dictionary(scancodes) { first, _ in first }
            var deadKey: UInt32 = 0
            return reports.reduce(into: "") { text, report in
                guard let report, let usage = report.usages.first, let scancode = positions[usage] else { return }
                let held = [KeyModifiers.shift, .option].filter {
                    report.modifiers & KeyboardReport.hidModifiers(for: $0) != 0
                }
                text += sign(of: scancode, with: KeyModifiers(held), after: &deadKey)
            }
        }

        func text(of actions: [InjectedHIDAction]) -> String {
            var deadKey: UInt32 = 0
            return actions.reduce(into: "") { text, action in
                if case let .key(scancode, isDown: true, modifiers) = action {
                    text += sign(of: scancode, with: modifiers, after: &deadKey)
                }
            }
        }

        func sign(of scancode: UInt16, with modifiers: KeyModifiers) -> String {
            var deadKey: UInt32 = 0
            let sign = sign(of: scancode, with: modifiers, after: &deadKey)
            return deadKey == 0 ? sign : self.sign(of: Self.space, with: [], after: &deadKey)
        }

        private func sign(of scancode: UInt16, with modifiers: KeyModifiers, after deadKey: inout UInt32) -> String {
            let states: [(KeyModifiers, Int)] = [
                (.shift, shiftKey), (.control, controlKey), (.option, optionKey), (.command, cmdKey)
            ]
            let state = states.filter { modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 >> 8 }
            return data.withUnsafeBytes { bytes in
                var units = [UniChar](repeating: 0, count: 8)
                var count = 0
                UCKeyTranslate(
                    bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self),
                    scancode,
                    UInt16(kUCKeyActionDown),
                    UInt32(state),
                    Self.ansiKeyboard,
                    0,
                    &deadKey,
                    units.count,
                    &count,
                    &units
                )
                return String(utf16CodeUnits: units, count: count)
            }
        }
    }

    final class LayoutMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking {
        private struct State {
            var layout: MacKeyLayout
            var actions: [InjectedHIDAction] = []
        }

        private let state: Mutex<State>

        init(_ layout: MacKeyLayout) {
            state = Mutex(State(layout: layout))
        }

        var keyLayout: MacKeyLayout {
            state.withLock(\.layout)
        }

        func select(_ layout: MacKeyLayout) {
            state.withLock { $0.layout = layout }
        }

        func takeActions() -> [InjectedHIDAction] {
            state.withLock { state in
                defer { state.actions = [] }
                return state.actions
            }
        }

        func inject(_ action: InjectedHIDAction) {
            state.withLock { $0.actions.append(action) }
        }

        func isAccessibilityTrusted() -> Bool {
            true
        }

        func isScreenLocked() -> Bool {
            false
        }

        func isSecureEventInputEnabled() -> Bool {
            false
        }
    }
#endif
