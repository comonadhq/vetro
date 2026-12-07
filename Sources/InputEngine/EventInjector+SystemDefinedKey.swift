#if os(macOS)
    import AppKit
    import CoreGraphics

    public extension CGEventInjector {
        static let auxControlButtonsSubtype: Int16 = 8
        static let systemKeyDownState: Int32 = 0x0A
        static let systemKeyUpState: Int32 = 0x0B

        static func systemDefinedKeyData1(keyType: Int32, isDown: Bool) -> Int {
            let state = isDown ? systemKeyDownState : systemKeyUpState
            return Int((keyType << 16) | (state << 8))
        }

        static func makeSystemDefinedKeyEvent(keyType: Int32, isDown: Bool) -> CGEvent? {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0x0A00 : 0x0B00)
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: auxControlButtonsSubtype,
                data1: systemDefinedKeyData1(keyType: keyType, isDown: isDown),
                data2: -1
            )
            return event?.cgEvent
        }

        func postSystemDefinedKey(keyType: Int32, isDown: Bool) throws(InputEngineError) {
            guard let event = Self.makeSystemDefinedKeyEvent(keyType: keyType, isDown: isDown) else {
                throw .eventCreationFailed("failed to construct systemDefined CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }
    }
#endif
