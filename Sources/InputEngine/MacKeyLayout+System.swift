#if os(macOS)
    import Carbon.HIToolbox
    import CoreProtocol
    import Foundation

    public extension MacKeyLayout {
        @MainActor
        static func currentSystem() -> Self {
            guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
                  let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
            else {
                return Self()
            }
            let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
            return Self(layoutData: data, keyboardType: UInt32(LMGetKbdType()))
        }

        init(layoutData: Data, keyboardType: UInt32) {
            let reader = KeyLayoutReader(data: layoutData, keyboardType: keyboardType)
            self.init { reader.keys(at: KeyLayoutReader.signScancodes, with: $0) }
        }
    }

    struct KeyLayoutReader {
        private static let space: UInt16 = 0x31
        static let signScancodes = USKeyLabel.scancodes + [0x0A, 0x5D, 0x5E]
        private static let carbonBits: [(KeyModifiers, Int)] = [
            (.shift, shiftKey), (.option, optionKey), (.command, cmdKey)
        ]

        let data: Data
        let keyboardType: UInt32

        func keys(at scancodes: [UInt16], with modifiers: KeyModifiers) -> [SignKey] {
            scancodes.compactMap { scancode in
                var deadKey: UInt32 = 0
                let live = sign(of: scancode, with: modifiers, after: &deadKey)
                let isDeadKey = deadKey != 0
                guard let sign = isDeadKey ? sign(of: Self.space, with: [], after: &deadKey) : live else {
                    return nil
                }
                return SignKey(sign: sign, press: MacKeyPress(
                    scancode: scancode, modifiers: modifiers.subtracting(.command), isDeadKey: isDeadKey
                ))
            }
        }

        private func sign(
            of scancode: UInt16,
            with modifiers: KeyModifiers,
            after deadKey: inout UInt32
        ) -> UnicodeScalar? {
            let state = Self.carbonBits.filter { modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 >> 8 }
            guard data.count >= MemoryLayout<UCKeyboardLayout>.size else {
                return nil
            }
            return data.withUnsafeBytes { bytes in
                guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                    return nil
                }
                var units = [UniChar](repeating: 0, count: 4)
                var count = 0
                let status = UCKeyTranslate(
                    layout,
                    scancode,
                    UInt16(kUCKeyActionDown),
                    UInt32(state),
                    keyboardType,
                    0,
                    &deadKey,
                    units.count,
                    &count,
                    &units
                )
                guard status == noErr, count == 1, let sign = UnicodeScalar(units[0]),
                      sign.value >= 0x20, sign.value != 0x7F
                else {
                    return nil
                }
                return sign
            }
        }
    }
#endif
