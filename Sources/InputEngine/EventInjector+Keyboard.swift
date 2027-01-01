#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import Foundation

    extension CGEventInjector {
        private static let intrinsicKeyFlags: CGEventFlags = [
            .maskSecondaryFn,
            .maskNumericPad,
            .maskNonCoalesced
        ]
        private static let space = ASCIICapableKeystroke(hidUsage: 0x2C)

        func injectKeyboardAction(
            _ action: InjectedHIDAction,
            secureInputActive: Bool
        ) throws(InputEngineError) {
            switch action {
            case let .key(scancode, isDown, modifiers):
                if try postKeyViaVirtualKeyboardIfApplicable(
                    scancode: scancode,
                    isDown: isDown,
                    modifiers: modifiers,
                    secureInputActive: secureInputActive
                ) {
                    return
                }
                try postKeyEvent(
                    source: requireEventSource(),
                    scancode: scancode,
                    isDown: isDown,
                    modifiers: modifiers
                )
            case let .modifierFlags(modifiers):
                if modifiers.isEmpty {
                    releaseVirtualKeyboardHeldKeys()
                }
                try postFlagsChanged(source: requireEventSource(), modifiers: modifiers)
            case let .unicodeText(text):
                if secureInputActive {
                    try postSecureUnicodeText(text: text)
                } else {
                    try postUnicodeText(text: text)
                }
            default:
                break
            }
        }

        func releaseVirtualKeyboardHeldKeys() {
            guard let virtualKeyboard else {
                return
            }
            let neutral = virtualKeyboardTracker.withLock { tracker -> Data? in
                tracker.releaseAll().map(KeyboardReport.encode)
            }
            if let neutral {
                try? virtualKeyboard.send(neutral)
            }
        }

        func releaseAndCloseVirtualKeyboard() {
            guard let virtualKeyboard else {
                return
            }
            releaseVirtualKeyboardHeldKeys()
            virtualKeyboard.close()
        }

        private func postKeyViaVirtualKeyboardIfApplicable(
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers,
            secureInputActive: Bool
        ) throws(InputEngineError) -> Bool {
            guard let virtualKeyboard else {
                return false
            }
            if !isDown {
                return sendVirtualRelease(scancode: scancode, modifiers: modifiers, through: virtualKeyboard)
            }
            guard secureInputActive else {
                return false
            }
            return sendVirtualPress(scancode: scancode, modifiers: modifiers, through: virtualKeyboard)
        }

        private func sendVirtualRelease(
            scancode: UInt16,
            modifiers: KeyModifiers,
            through virtualKeyboard: any VirtualKeyboardPort
        ) -> Bool {
            let releaseReport = virtualKeyboardTracker.withLock { tracker -> Data? in
                tracker.release(scancode: scancode, modifiers: modifiers).map(KeyboardReport.encode)
            }
            guard let releaseReport else {
                return false
            }
            do {
                try virtualKeyboard.send(releaseReport)
                return true
            } catch {
                releaseAndCloseVirtualKeyboard()
                return false
            }
        }

        private func sendVirtualPress(
            scancode: UInt16,
            modifiers: KeyModifiers,
            through virtualKeyboard: any VirtualKeyboardPort
        ) -> Bool {
            let pressReport = virtualKeyboardTracker.withLock { tracker -> Data? in
                tracker.press(scancode: scancode, modifiers: modifiers).map(KeyboardReport.encode)
            }
            guard let pressReport else {
                return false
            }
            do {
                try virtualKeyboard.send(pressReport)
                return true
            } catch {
                _ = virtualKeyboardTracker.withLock { $0.release(scancode: scancode, modifiers: []) }
                releaseAndCloseVirtualKeyboard()
                return false
            }
        }

        private func postSecureUnicodeText(text: String) throws(InputEngineError) {
            guard !text.isEmpty else {
                return
            }
            let layoutMap = virtualKeyboard != nil ? layoutMapProvider() : nil
            for scalar in text.unicodeScalars {
                if let virtualKeyboard,
                   let keystroke = layoutMap?.keystroke(for: scalar),
                   sendVirtualSign(keystroke, through: virtualKeyboard) {
                    continue
                }
                for pair in try Self.makeIsolatedSingleScalarUnicodeEvents(for: String(scalar)) {
                    postKeyboardCGEvent(pair.keyDown)
                    postKeyboardCGEvent(pair.keyUp)
                }
            }
        }

        private func sendVirtualSign(
            _ keystroke: ASCIICapableKeystroke,
            through virtualKeyboard: any VirtualKeyboardPort
        ) -> Bool {
            sendVirtualKeystroke(keystroke, through: virtualKeyboard)
                && (!keystroke.isDeadKey || sendVirtualKeystroke(Self.space, through: virtualKeyboard))
        }

        private func sendVirtualKeystroke(
            _ keystroke: ASCIICapableKeystroke,
            through virtualKeyboard: any VirtualKeyboardPort
        ) -> Bool {
            let pressState = KeyboardReportState(
                modifiers: keystroke.hidModifiers,
                usages: [keystroke.hidUsage]
            )
            let press = KeyboardReport.encode(pressState)
            let release = KeyboardReport.encode(.neutral)
            virtualKeyboardTracker.withLock { $0.beginKeystroke(pressState) }
            do {
                try virtualKeyboard.send(press)
            } catch {
                releaseAndCloseVirtualKeyboard()
                return false
            }
            keystrokePacing()
            do {
                try virtualKeyboard.send(release)
                virtualKeyboardTracker.withLock { $0.endKeystroke() }
                keystrokePacing()
            } catch {
                releaseAndCloseVirtualKeyboard()
            }
            return true
        }

        public static func cgEventFlags(for modifiers: KeyModifiers) -> CGEventFlags {
            var flags: CGEventFlags = []
            if modifiers.contains(.shift) {
                flags.insert(.maskShift)
            }
            if modifiers.contains(.control) {
                flags.insert(.maskControl)
            }
            if modifiers.contains(.option) {
                flags.insert(.maskAlternate)
            }
            if modifiers.contains(.command) {
                flags.insert(.maskCommand)
            }
            if modifiers.contains(.capsLock) {
                flags.insert(.maskAlphaShift)
            }
            return flags
        }

        public static func isModifierScancode(_ scancode: UInt16) -> Bool {
            switch scancode {
            case 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E:
                true
            default:
                false
            }
        }

        public static func makeKeyEvent(
            source: CGEventSource?,
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers
        ) -> CGEvent? {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: scancode, keyDown: isDown),
                  let ownFlags = Self.ownFlags(ofKey: scancode, isDown: isDown)
            else {
                return nil
            }
            if Self.isModifierScancode(scancode) {
                event.type = .flagsChanged
            }
            event.flags = Self.keyEventFlags(
                ownFlags: ownFlags.intersection(Self.intrinsicKeyFlags),
                keyboardFlags: event.flags,
                modifiers: modifiers
            )
            return event
        }

        private func postKeyEvent(
            source: CGEventSource,
            scancode: UInt16,
            isDown: Bool,
            modifiers: KeyModifiers
        ) throws(InputEngineError) {
            guard let event = Self.makeKeyEvent(
                source: source,
                scancode: scancode,
                isDown: isDown,
                modifiers: modifiers
            ) else {
                throw .eventCreationFailed("failed to construct keyboard CGEvent")
            }
            postKeyboardCGEvent(event)
        }

        private func postFlagsChanged(source: CGEventSource, modifiers: KeyModifiers) throws(InputEngineError) {
            guard let event = CGEvent(source: source) else {
                throw .eventCreationFailed("failed to construct flagsChanged CGEvent")
            }
            event.type = .flagsChanged
            event.flags = Self.cgEventFlags(for: modifiers)
            postKeyboardCGEvent(event)
        }

        public static func utf16EventChunks(for text: String, maxUnits: Int = 20) -> [[UniChar]] {
            TypedText.pieces(of: text, limit: maxUnits) { $0.utf16.count }.map { Array($0.utf16) }
        }

        public static func makeIsolatedSingleScalarUnicodeEvents(
            for text: String
        ) throws(InputEngineError) -> [(keyDown: CGEvent, keyUp: CGEvent)] {
            try makeIsolatedUnicodePairs(slices: text.unicodeScalars.map { Array(String($0).utf16) })
        }

        public static func makeIsolatedUnicodeEvents(
            for text: String
        ) throws(InputEngineError) -> [(keyDown: CGEvent, keyUp: CGEvent)] {
            try makeIsolatedUnicodePairs(slices: utf16EventChunks(for: text))
        }

        private static func makeIsolatedUnicodePairs(
            slices: [[UniChar]]
        ) throws(InputEngineError) -> [(keyDown: CGEvent, keyUp: CGEvent)] {
            guard let source = CGEventSource(stateID: .privateState) else {
                throw .eventCreationFailed("CGEventSource unavailable")
            }
            var pairs: [(keyDown: CGEvent, keyUp: CGEvent)] = []
            for var slice in slices {
                guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                else {
                    throw .eventCreationFailed("failed to construct unicode CGEvent")
                }
                keyDown.flags = []
                keyUp.flags = []
                keyDown.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                keyUp.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                pairs.append((keyDown: keyDown, keyUp: keyUp))
            }
            return pairs
        }

        private func postUnicodeText(text: String) throws(InputEngineError) {
            for pair in try Self.makeIsolatedUnicodeEvents(for: text) {
                postKeyboardCGEvent(pair.keyDown)
                postKeyboardCGEvent(pair.keyUp)
            }
        }
    }
#endif
