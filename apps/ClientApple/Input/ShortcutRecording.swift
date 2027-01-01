import CoreProtocol

struct ShortcutRecording: Equatable, Sendable {
    private var held: KeyModifiers = []
    private var ownModifiers: KeyModifiers = []
    private(set) var scancode: UInt16?

    init(_ keyStroke: ShortcutKeyStroke? = nil) {
        held = keyStroke?.modifiers ?? []
        scancode = keyStroke?.scancode
    }

    var modifiers: KeyModifiers {
        held.union(ownModifiers)
    }

    var keyStroke: ShortcutKeyStroke? {
        scancode.map { ShortcutKeyStroke(scancode: $0, modifiers: modifiers) }
    }

    func isChosen(_ cap: MacKeyboardView.KeyCap) -> Bool {
        cap.scancode == scancode && cap.extraModifiers == ownModifiers
    }

    static func canRecord(_ role: MacKeyboardView.Role) -> Bool {
        switch role {
        case .type, .modifier, .function: true
        case .system, .dictation, .dictationLanguage: false
        }
    }

    mutating func press(_ role: MacKeyboardView.Role) {
        switch role {
        case let .modifier(modifier):
            if modifiers.contains(modifier) {
                held.subtract(modifier)
                ownModifiers.subtract(modifier)
            } else {
                held.formUnion(modifier)
            }
        case let .type(cap):
            scancode = cap.scancode
            ownModifiers = cap.extraModifiers
        case .system, .dictation, .dictationLanguage, .function:
            break
        }
    }

    @discardableResult
    mutating func pressHardware(hidUsage: UInt16, characters: String = "", modifiers pressed: KeyModifiers) -> Bool {
        guard let code = MacKeycodeMap.macVirtualKey(forHIDUsage: hidUsage),
              ShortcutKeyStroke(scancode: code, modifiers: []).shown != nil
        else {
            return false
        }
        let cap = Self.drawnKey(for: characters, at: code, withShift: pressed.contains(.shift))
        scancode = cap?.scancode ?? code
        held = pressed.subtracting(.capsLock)
        ownModifiers = cap?.extraModifiers ?? []
        return true
    }

    private static func drawnKey(
        for characters: String,
        at code: UInt16,
        withShift: Bool
    ) -> MacKeyboardView.KeyCap? {
        guard USKeyLabel(scancode: code)?.isDigit == false, characters.count == 1,
              let cap = characters.first.flatMap(MacKeyboardView.cap(typing:)),
              USKeyLabel(scancode: cap.scancode)?.isDigit == false,
              cap.extraModifiers.isEmpty || !withShift
        else {
            return nil
        }
        return cap
    }
}

extension ShortcutKeyStroke {
    private static let menuSigns = ["Esc": "⎋", "⏎": "↩"]

    var shown: MenuShortcut? {
        guard let label = MacKeyboardView.label(ofScancode: scancode) else {
            return nil
        }
        return try? MenuShortcut(modifiers: modifiers.subtracting(.capsLock), key: Self.menuSigns[label] ?? label)
    }
}
