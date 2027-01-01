import CoreGraphics
import CoreProtocol
import Foundation

nonisolated extension MacKeyboardView {
    struct KeyCap: Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        let scancode: UInt16
        let extraModifiers: KeyModifiers

        init(id: String, label: String, scancode: UInt16, extraModifiers: KeyModifiers = []) {
            self.id = id
            self.label = label
            self.scancode = scancode
            self.extraModifiers = extraModifiers
        }

        static let shiftedLabels: [String: String] = [
            "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
            "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|", ";": ":", "'": "\"", "`": "~", ",": "<", ".": ">",
            "/": "?"
        ]
    }

    enum Arrangement: CaseIterable, Sendable {
        case block
        case joined
        case halves
        case row
        case sides

        static let macKeyboards: [Self] = [.block, .joined, .halves]
    }

    enum Layer: CaseIterable, Sendable {
        case base
        case function
    }

    enum Role: Equatable, Sendable {
        case type(KeyCap)
        case modifier(KeyModifiers)
        case system(SystemAction)
        case dictation
        case dictationLanguage(String)
        case function
    }

    struct Key: Identifiable, Equatable, Sendable {
        let role: Role
        var span: CGFloat = 1
        var idSuffix = ""

        var id: String {
            switch role {
            case let .type(cap): cap.id + idSuffix
            case let .modifier(modifier): "modifier-\(modifier.rawValue)-left"
            case let .system(action): "system-\(action.rawValue)"
            case .dictation: "dictation"
            case .dictationLanguage: "dictation-language"
            case .function: "fn"
            }
        }

        var cap: KeyCap? {
            guard case let .type(cap) = role else {
                return nil
            }
            return cap
        }

        var modifier: KeyModifiers? {
            guard case let .modifier(modifier) = role else {
                return nil
            }
            return modifier
        }

        var changesOtherKeys: Bool {
            modifier != nil || role == .function
        }

        var systemAction: SystemAction? {
            guard case let .system(action) = role else {
                return nil
            }
            return action
        }

        var repeatsWhileHeld: Bool {
            guard let cap else {
                return false
            }
            return MacKeyboardView.repeatingScancodes.contains(cap.scancode)
        }
    }

    struct Section: Equatable, Sendable {
        let columns: CGFloat
        let rows: [[Key]]
    }

    static func layout(
        _ arrangement: Arrangement,
        layer: Layer,
        toolbar: KeyboardToolbarConfiguration = .default,
        arrowsClick: Bool = false,
        isLeftHanded: Bool = false,
        languageCode: String? = nil
    ) -> [Section] {
        let slots = LayerSlots(layer: layer, isBlock: arrangement == .block, toolbar: toolbar.normalized())
        switch arrangement {
        case .block:
            return [Section(columns: 10, rows: blockRows(
                slots,
                middle: microphoneAndSpace(span: 3.1, isLeftHanded: isLeftHanded, languageCode: languageCode)
            ))]
        case .halves:
            let (near, far) = isLeftHanded ? (typing(slash), microphone) : (microphone, typing(slash))
            let last = [near] + languageAndSpace(span: 3, languageCode: languageCode)
            return [
                Section(columns: 6, rows: leftRows(slots, last: last)),
                Section(columns: 6, rows: rightRows(slots, space: 2, corner: far))
            ]
        case .joined:
            let last = microphoneAndSpace(span: 5, isLeftHanded: isLeftHanded, languageCode: languageCode)
            let rows = zip(leftRows(slots, last: last), rightRows(slots, space: 0, corner: typing(slash)))
                .map { $0 + $1 }
            return [Section(columns: 12, rows: rows)]
        case .row:
            let arrows = arrowsClick ? [typing(space, span: 4)] : typing(arrowKeys)
            return [Section(columns: 10, rows: [writingKeys + slots.modifiers + arrows])]
        case .sides:
            let arrows = typing(arrowKeys)
            let lastRows = arrowsClick
                ? [[typing(space, span: 3)]]
                : [[arrows[2]], [arrows[0], arrows[1], arrows[3]]]
            return [
                Section(columns: 3, rows: [writingKeys, slots.modifiers]),
                Section(columns: 3, rows: lastRows)
            ]
        }
    }
}

nonisolated extension MacKeyboardView {
    private struct LayerSlots {
        let digits: [Key]
        let top: [Key]
        let middle: [Key]
        let bottom: [Key]
        let delete: Key
        let arrows: [Key]
        let modifiers: [Key]

        init(layer: Layer, isBlock: Bool, toolbar: KeyboardToolbarConfiguration) {
            modifiers = toolbar.modifierRow.compactMap { id in
                MacKeyboardView.modifiers.first { $0.id == id }
            }
            switch layer {
            case .base:
                digits = typing(digitRow)
                top = typing(topLetters)
                middle = typing(middleLetters)
                bottom = typing(bottomLetters)
                delete = Key(role: .type(deleteBackward))
                arrows = typing(arrowKeys)
            case .function:
                let functions = typing(toolbar.functionKeysRow.compactMap { id in
                    functionKeys.first { $0.id == id }
                })
                let media = Self.actions(toolbar.mediaControlsRow, from: functionLayerMediaActions)
                digits = Array(functions.prefix(10))
                top = functions.suffix(2) + typing(isBlock ? blockMarks : wideMarks)
                middle = Self.actions(toolbar.systemActionsRow, from: functionLayerSystemActions)
                    + typing(isBlock ? blockExtraMarks : wideExtraMarks)
                    + [media[5]]
                bottom = media.prefix(5) + media.suffix(2)
                delete = Key(role: .type(deleteForward))
                arrows = typing(pageKeys)
            }
        }

        private static func actions(_ ids: [String], from actions: [SystemAction]) -> [Key] {
            let keys = actions.map { Key(role: .system($0)) }
            return ids.compactMap { id in keys.first { $0.id == id } }
        }
    }

    private static func typing(_ caps: [KeyCap]) -> [Key] {
        caps.map { Key(role: .type($0)) }
    }

    private static func typing(_ cap: KeyCap, span: CGFloat = 1, idSuffix: String = "") -> Key {
        Key(role: .type(cap), span: span, idSuffix: idSuffix)
    }

    private static var writingKeys: [Key] {
        [typing(escape), typing(tab), Key(role: .modifier(.shift))]
    }

    private static var microphone: Key {
        Key(role: .dictation)
    }

    private static func languageAndSpace(span: CGFloat, languageCode: String?) -> [Key] {
        guard let languageCode else {
            return [typing(space, span: span)]
        }
        return [Key(role: .dictationLanguage(languageCode)), typing(space, span: span - 1)]
    }

    private static func microphoneAndSpace(span: CGFloat, isLeftHanded: Bool, languageCode: String?) -> [Key] {
        let keys = [microphone] + languageAndSpace(span: span, languageCode: languageCode)
        return isLeftHanded ? keys.reversed() : keys
    }

    private static func blockRows(_ slots: LayerSlots, middle: [Key]) -> [[Key]] {
        let shift = Key(role: .modifier(.shift), span: 1.5)
        var delete = slots.delete
        delete.span = 1.5
        let lastRow = [Key(role: .function)] + slots.modifiers + slots.arrows
        return [
            slots.digits,
            slots.top,
            slots.middle,
            [shift] + slots.bottom + [delete],
            [typing(escape, span: 1.2), typing(tab, span: 1.2)]
                + middle
                + [typing(comma), typing(period), typing(returnKey, span: 1.5)],
            lastRow.map { Key(role: $0.role, span: 1.25) }
        ]
    }

    private static func leftRows(_ slots: LayerSlots, last: [Key]) -> [[Key]] {
        [
            [typing(escape)] + slots.digits.prefix(5),
            [typing(tab)] + slots.top.prefix(5),
            [slots.modifiers[0]] + slots.middle.prefix(5),
            [Key(role: .modifier(.shift))] + slots.bottom.prefix(5),
            [Key(role: .function), slots.modifiers[1]] + last
        ]
    }

    private static func rightRows(_ slots: LayerSlots, space spaceSpan: CGFloat, corner: Key) -> [[Key]] {
        let secondSpace = spaceSpan > 0 ? [typing(space, span: spaceSpan, idSuffix: "-right")] : []
        return [
            slots.digits.suffix(5) + [slots.delete],
            slots.top.suffix(5) + [typing(minus)],
            slots.middle.suffix(4) + [typing(apostrophe), typing(returnKey)],
            slots.bottom.suffix(2) + [typing(comma), typing(period), slots.arrows[2], corner],
            secondSpace + [slots.modifiers[2], slots.arrows[0], slots.arrows[1], slots.arrows[3]]
        ]
    }

    private static let modifiers: [Key] = [
        Key(role: .modifier(.control)),
        Key(role: .modifier(.option)),
        Key(role: .modifier(.command))
    ]

    private static let functionLayerSystemActions: [SystemAction] = [
        .spotlight,
        .missionControl,
        .spaceLeft,
        .spaceRight,
        .appSwitcher
    ]

    private static let functionLayerMediaActions: [SystemAction] = [
        .brightnessDown,
        .brightnessUp,
        .mediaPrevious,
        .mediaPlayPause,
        .mediaNext,
        .volumeMute,
        .volumeDown,
        .volumeUp
    ]

    private static let repeatingScancodes = Set(
        (arrowKeys + pageKeys + [deleteBackward, deleteForward]).map(\.scancode)
    )

    static func cap(typing character: Character) -> KeyCap? {
        switch character {
        case "\n": return returnKey
        case " ": return space
        default: break
        }
        let label = character.uppercased()
        return (digitRow + topLetters + middleLetters + bottomLetters + marks).lazy.compactMap { cap in
            if cap.label == label {
                return cap
            }
            guard KeyCap.shiftedLabels[cap.label] == label else {
                return nil
            }
            return KeyCap(id: label, label: label, scancode: cap.scancode, extraModifiers: [.shift])
        }.first
    }

    static func label(ofScancode scancode: UInt16) -> String? {
        let others = [escape, tab, deleteBackward, deleteForward, returnKey, space] + arrowKeys + pageKeys
        return writingLabel(ofScancode: scancode)
            ?? (others + functionKeys).first { $0.scancode == scancode }?.label
    }

    static func writingLabel(ofScancode scancode: UInt16) -> String? {
        (digitRow + topLetters + middleLetters + bottomLetters + marks).first { $0.scancode == scancode }?.label
    }

    private static let marks = [
        comma, period, slash, minus, apostrophe, equals, leftBracket, rightBracket, backslash, semicolon, backtick
    ]

    private static let escape = KeyCap(id: "esc", label: "Esc", scancode: MacKeycodeMap.escape)
    private static let tab = KeyCap(id: "tab", label: "⇥", scancode: MacKeycodeMap.tab)
    static let deleteBackward = KeyCap(id: "delete", label: "⌫", scancode: MacKeycodeMap.deleteBackward)
    private static let deleteForward = KeyCap(id: "forward-delete", label: "⌦", scancode: MacKeycodeMap.forwardDelete)
    static let returnKey = KeyCap(id: "return", label: "⏎", scancode: MacKeycodeMap.returnKey)
    private static let space = KeyCap(id: "space", label: "Space", scancode: MacKeycodeMap.space)

    private static let comma = KeyCap(id: ",", label: ",", scancode: 0x2B)
    private static let period = KeyCap(id: ".", label: ".", scancode: 0x2F)
    private static let slash = KeyCap(id: "/", label: "/", scancode: 0x2C)
    private static let minus = KeyCap(id: "-", label: "-", scancode: 0x1B)
    private static let apostrophe = KeyCap(id: "'", label: "'", scancode: 0x27)
    private static let equals = KeyCap(id: "=", label: "=", scancode: 0x18)
    private static let leftBracket = KeyCap(id: "[", label: "[", scancode: 0x21)
    private static let rightBracket = KeyCap(id: "]", label: "]", scancode: 0x1E)
    private static let backslash = KeyCap(id: "\\", label: "\\", scancode: 0x2A)
    private static let semicolon = KeyCap(id: ";", label: ";", scancode: 0x29)
    private static let backtick = KeyCap(id: "`", label: "`", scancode: 0x32)
    private static let colon = KeyCap(id: ":", label: ":", scancode: 0x29, extraModifiers: [.shift])
    private static let question = KeyCap(id: "?", label: "?", scancode: 0x2C, extraModifiers: [.shift])
    private static let quote = KeyCap(id: "\"", label: "\"", scancode: 0x27, extraModifiers: [.shift])
    private static let leftParenthesis = KeyCap(id: "(", label: "(", scancode: 0x19, extraModifiers: [.shift])
    private static let rightParenthesis = KeyCap(id: ")", label: ")", scancode: 0x1D, extraModifiers: [.shift])

    private static let blockMarks = [minus, apostrophe, slash, semicolon, equals, leftBracket, rightBracket, backslash]
    private static let blockExtraMarks = [question, colon, backtick]
    private static let wideMarks = [equals, leftBracket, rightBracket, backslash, semicolon, colon, question, backtick]
    private static let wideExtraMarks = [leftParenthesis, rightParenthesis, quote]

    static let arrowKeys: [KeyCap] = [
        KeyCap(id: "left", label: "←", scancode: MacKeycodeMap.leftArrow),
        KeyCap(id: "down", label: "↓", scancode: MacKeycodeMap.downArrow),
        KeyCap(id: "up", label: "↑", scancode: MacKeycodeMap.upArrow),
        KeyCap(id: "right", label: "→", scancode: MacKeycodeMap.rightArrow)
    ]

    private static let pageKeys: [KeyCap] = [
        KeyCap(id: "home", label: "↖", scancode: 0x73),
        KeyCap(id: "page-down", label: "⇟", scancode: 0x79),
        KeyCap(id: "page-up", label: "⇞", scancode: 0x74),
        KeyCap(id: "end", label: "↘", scancode: 0x77)
    ]

    private static let functionKeys: [KeyCap] = [
        KeyCap(id: "f1", label: "F1", scancode: 0x7A),
        KeyCap(id: "f2", label: "F2", scancode: 0x78),
        KeyCap(id: "f3", label: "F3", scancode: 0x63),
        KeyCap(id: "f4", label: "F4", scancode: 0x76),
        KeyCap(id: "f5", label: "F5", scancode: 0x60),
        KeyCap(id: "f6", label: "F6", scancode: 0x61),
        KeyCap(id: "f7", label: "F7", scancode: 0x62),
        KeyCap(id: "f8", label: "F8", scancode: 0x64),
        KeyCap(id: "f9", label: "F9", scancode: 0x65),
        KeyCap(id: "f10", label: "F10", scancode: 0x6D),
        KeyCap(id: "f11", label: "F11", scancode: 0x67),
        KeyCap(id: "f12", label: "F12", scancode: 0x6F)
    ]

    private static let digitRow: [KeyCap] = [
        KeyCap(id: "1", label: "1", scancode: 0x12),
        KeyCap(id: "2", label: "2", scancode: 0x13),
        KeyCap(id: "3", label: "3", scancode: 0x14),
        KeyCap(id: "4", label: "4", scancode: 0x15),
        KeyCap(id: "5", label: "5", scancode: 0x17),
        KeyCap(id: "6", label: "6", scancode: 0x16),
        KeyCap(id: "7", label: "7", scancode: 0x1A),
        KeyCap(id: "8", label: "8", scancode: 0x1C),
        KeyCap(id: "9", label: "9", scancode: 0x19),
        KeyCap(id: "0", label: "0", scancode: 0x1D)
    ]

    private static let topLetters: [KeyCap] = [
        KeyCap(id: "q", label: "Q", scancode: MacKeycodeMap.keyQ),
        KeyCap(id: "w", label: "W", scancode: MacKeycodeMap.keyW),
        KeyCap(id: "e", label: "E", scancode: MacKeycodeMap.keyE),
        KeyCap(id: "r", label: "R", scancode: MacKeycodeMap.keyR),
        KeyCap(id: "t", label: "T", scancode: MacKeycodeMap.keyT),
        KeyCap(id: "y", label: "Y", scancode: MacKeycodeMap.keyY),
        KeyCap(id: "u", label: "U", scancode: 0x20),
        KeyCap(id: "i", label: "I", scancode: 0x22),
        KeyCap(id: "o", label: "O", scancode: 0x1F),
        KeyCap(id: "p", label: "P", scancode: 0x23)
    ]

    private static let middleLetters: [KeyCap] = [
        KeyCap(id: "a", label: "A", scancode: MacKeycodeMap.keyA),
        KeyCap(id: "s", label: "S", scancode: MacKeycodeMap.keyS),
        KeyCap(id: "d", label: "D", scancode: MacKeycodeMap.keyD),
        KeyCap(id: "f", label: "F", scancode: MacKeycodeMap.keyF),
        KeyCap(id: "g", label: "G", scancode: MacKeycodeMap.keyG),
        KeyCap(id: "h", label: "H", scancode: MacKeycodeMap.keyH),
        KeyCap(id: "j", label: "J", scancode: 0x26),
        KeyCap(id: "k", label: "K", scancode: 0x28),
        KeyCap(id: "l", label: "L", scancode: 0x25)
    ]

    private static let bottomLetters: [KeyCap] = [
        KeyCap(id: "z", label: "Z", scancode: MacKeycodeMap.keyZ),
        KeyCap(id: "x", label: "X", scancode: MacKeycodeMap.keyX),
        KeyCap(id: "c", label: "C", scancode: MacKeycodeMap.keyC),
        KeyCap(id: "v", label: "V", scancode: MacKeycodeMap.keyV),
        KeyCap(id: "b", label: "B", scancode: MacKeycodeMap.keyB),
        KeyCap(id: "n", label: "N", scancode: 0x2D),
        KeyCap(id: "m", label: "M", scancode: 0x2E)
    ]
}
