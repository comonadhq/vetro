#if os(macOS)
    import CoreGraphics
    import CoreProtocol

    public extension CGEventInjector {
        static func ownFlags(ofKey scancode: UInt16, isDown: Bool) -> CGEventFlags? {
            guard let source = CGEventSource(stateID: .privateState) else {
                return nil
            }
            return CGEvent(keyboardEventSource: source, virtualKey: scancode, keyDown: isDown)?.flags
        }

        static func keyEventFlags(
            ownFlags: CGEventFlags,
            keyboardFlags: CGEventFlags,
            modifiers: KeyModifiers
        ) -> CGEventFlags {
            ownFlags.union(keyboardFlags.intersection(.maskNonCoalesced)).union(cgEventFlags(for: modifiers))
        }
    }
#endif
