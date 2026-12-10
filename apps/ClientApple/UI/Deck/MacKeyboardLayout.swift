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
    }

    enum Page: CaseIterable, Sendable {
        case letters
        case symbols
        case shiftedSymbols
    }

    enum FunctionRow: String, CaseIterable, Sendable {
        case systemActions
        case mediaControls
        case functionKeys

        var toggled: Self {
            switch self {
            case .systemActions: .mediaControls
            case .mediaControls: .functionKeys
            case .functionKeys: .systemActions
            }
        }

        var accessibilityTitle: LocalizedStringResource {
            switch self {
            case .systemActions: "System Actions"
            case .mediaControls: "Media Controls"
            case .functionKeys: "F1 to F12"
            }
        }
    }

    enum WidthClass: CaseIterable, Sendable {
        case narrow
        case compact
        case wide

        init(width: CGFloat) {
            if width < 304 {
                self = .narrow
            } else if width < 600 {
                self = .compact
            } else {
                self = .wide
            }
        }
    }

    enum Side: Sendable {
        case left
        case right
    }

    struct ModifierKey: Equatable, Sendable {
        let modifier: KeyModifiers
        let side: Side
    }

    enum Role: Equatable, Sendable {
        case type(KeyCap)
        case modifier(ModifierKey)
        case system(SystemAction)
        case page(Page)
        case functionRowToggle
    }

    struct Key: Identifiable, Equatable, Sendable {
        let role: Role
        let span: CGFloat

        var id: String {
            switch role {
            case let .type(cap): cap.id
            case let .modifier(key): "modifier-\(key.modifier.rawValue)-\(key.side)"
            case let .system(action): "system-\(action.rawValue)"
            case let .page(page): "page-\(page)"
            case .functionRowToggle: "function-row"
            }
        }

        var cap: KeyCap? {
            guard case let .type(cap) = role else {
                return nil
            }
            return cap
        }

        var modifierKey: ModifierKey? {
            guard case let .modifier(key) = role else {
                return nil
            }
            return key
        }

        var systemAction: SystemAction? {
            guard case let .system(action) = role else {
                return nil
            }
            return action
        }
    }

    enum RowSizing: Sendable {
        case units
        case weights
    }

    struct Row: Equatable, Sendable {
        let sizing: RowSizing
        let keys: [Key]
    }

    struct CharacterBlock: Sendable {
        let top: [KeyCap]
        let middle: [KeyCap]
        let bottom: [KeyCap]
        let sizing: RowSizing
        let bottomLeading: Role
        let bottomTrailing: [Role]

        var caps: [KeyCap] {
            top + middle + bottom
        }
    }

    static func layout(
        page: Page,
        functionRow: FunctionRow,
        width: WidthClass,
        toolbar: KeyboardToolbarConfiguration = .default
    ) -> [Row] {
        let normalizedToolbar = toolbar.normalized()
        return [functionKeyRow(functionRow, toolbar: normalizedToolbar), numberRow(page)]
            + characterRows(page: page, width: width)
            + bottomRows(page: page, width: width, toolbar: normalizedToolbar)
    }

    static func shownModifiers(
        page: Page,
        functionRow: FunctionRow,
        width: WidthClass,
        toolbar: KeyboardToolbarConfiguration = .default
    ) -> KeyModifiers {
        layout(page: page, functionRow: functionRow, width: width, toolbar: toolbar)
            .flatMap(\.keys)
            .compactMap(\.modifierKey)
            .reduce(into: []) { $0.insert($1.modifier) }
    }

    static var symbolLayerKeys: [KeyCap] {
        digitRow + punctuationBlock.caps + shiftedDigitRow + shiftedPunctuationBlock.caps
    }
}

nonisolated extension MacKeyboardView {
    private static func typing(_ cap: KeyCap, span: CGFloat = 1) -> Key {
        Key(role: .type(cap), span: span)
    }

    private static func modifier(_ modifier: KeyModifiers, _ side: Side = .left, span: CGFloat) -> Key {
        Key(role: .modifier(ModifierKey(modifier: modifier, side: side)), span: span)
    }

    private static func functionKeyRow(_ functionRow: FunctionRow, toolbar: KeyboardToolbarConfiguration) -> Row {
        let canonicalKeys: [Key] = switch functionRow {
        case .systemActions:
            [typing(escape)] + functionRowSystemActions.map { Key(role: .system($0), span: 1) }
        case .mediaControls:
            [typing(escape)] + functionRowMediaActions.map { Key(role: .system($0), span: 1) }
        case .functionKeys:
            ([escape] + functionKeys).map { typing($0) }
        }
        let orderedKeys = reorder(canonicalKeys, by: toolbar.keyIDs(for: functionRow))
        return Row(sizing: .weights, keys: [Key(role: .functionRowToggle, span: 1)] + orderedKeys)
    }

    private static func numberRow(_ page: Page) -> Row {
        let caps = page == .shiftedSymbols ? shiftedDigitRow : digitRow
        return Row(sizing: .units, keys: caps.map { typing($0) })
    }

    private static func characterRows(page: Page, width: WidthClass) -> [Row] {
        let block = characterBlock(for: page)
        let edgeSpan: CGFloat = width == .wide ? 2.25 : 1.5
        return [
            Row(sizing: block.sizing, keys: block.top.map { typing($0) }),
            Row(sizing: block.sizing, keys: block.middle.map { typing($0) }),
            Row(
                sizing: block.sizing,
                keys: [Key(role: block.bottomLeading, span: edgeSpan)]
                    + block.bottom.map { typing($0) }
                    + block.bottomTrailing.map { Key(role: $0, span: edgeSpan) }
                    + [typing(deleteBackward, span: edgeSpan)]
            )
        ]
    }

    private static func characterBlock(for page: Page) -> CharacterBlock {
        switch page {
        case .letters: letterBlock
        case .symbols: punctuationBlock
        case .shiftedSymbols: shiftedPunctuationBlock
        }
    }

    private static func bottomRows(
        page: Page,
        width: WidthClass,
        toolbar: KeyboardToolbarConfiguration
    ) -> [Row] {
        let pageTarget: Page = page == .letters ? .symbols : .letters
        let arrows = arrowKeys.map { typing($0, span: width == .narrow ? 1 : 1.35) }
        switch width {
        case .wide:
            let wideLeftModifiers = reorder(
                [
                    typing(tab, span: 1.3),
                    modifier(.control, span: 1.3),
                    modifier(.option, span: 1.3),
                    modifier(.command, span: 1.3)
                ],
                by: toolbar.modifierRow
            )
            return [Row(sizing: .weights, keys: [
                Key(role: .page(pageTarget), span: 1.8)
            ] + wideLeftModifiers + [
                typing(space, span: 4.2),
                modifier(.command, .right, span: 1.3),
                modifier(.option, .right, span: 1.3),
                typing(returnKey, span: 1.9)
            ] + arrows)]
        case .compact:
            return [
                Row(sizing: .weights, keys: reorder(modifierStrip, by: toolbar.modifierRow)),
                Row(sizing: .weights, keys: [
                    Key(role: .page(pageTarget), span: 1.8),
                    typing(space, span: 3.4),
                    typing(returnKey, span: 1.9)
                ] + arrows)
            ]
        case .narrow:
            return [
                Row(sizing: .weights, keys: reorder(modifierStrip, by: toolbar.modifierRow)),
                Row(sizing: .weights, keys: [
                    Key(role: .page(pageTarget), span: 1),
                    typing(space, span: 1.6),
                    typing(returnKey, span: 1)
                ]),
                Row(sizing: .weights, keys: arrows)
            ]
        }
    }

    private static func reorder(_ keys: [Key], by preferredIDs: [String]) -> [Key] {
        let byID = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, $0) })
        var seen: Set<String> = []
        var result: [Key] = []
        result.reserveCapacity(keys.count)
        for id in preferredIDs where seen.insert(id).inserted {
            if let key = byID[id] {
                result.append(key)
            }
        }
        for key in keys where seen.insert(key.id).inserted {
            result.append(key)
        }
        return result
    }

    private static var modifierStrip: [Key] {
        [typing(tab), modifier(.control, span: 1), modifier(.option, span: 1), modifier(.command, span: 1)]
    }

    private static let functionRowSystemActions: [SystemAction] = [
        .spotlight,
        .missionControl,
        .spaceLeft,
        .spaceRight,
        .appSwitcher
    ]

    private static let functionRowMediaActions: [SystemAction] = [
        .brightnessDown,
        .brightnessUp,
        .mediaPrevious,
        .mediaPlayPause,
        .mediaNext,
        .volumeMute,
        .volumeDown,
        .volumeUp
    ]

    private static let escape = KeyCap(id: "esc", label: "Esc", scancode: MacKeycodeMap.escape)
    private static let tab = KeyCap(id: "tab", label: "⇥", scancode: MacKeycodeMap.tab)
    private static let deleteBackward = KeyCap(id: "delete", label: "⌫", scancode: MacKeycodeMap.deleteBackward)
    private static let returnKey = KeyCap(id: "return", label: "⏎", scancode: MacKeycodeMap.returnKey)
    private static let rightShift = Role.modifier(ModifierKey(modifier: .shift, side: .right))
    private static let space = KeyCap(id: "space", label: "Space", scancode: MacKeycodeMap.space)

    private static let arrowKeys: [KeyCap] = [
        KeyCap(id: "left", label: "←", scancode: MacKeycodeMap.leftArrow),
        KeyCap(id: "down", label: "↓", scancode: MacKeycodeMap.downArrow),
        KeyCap(id: "up", label: "↑", scancode: MacKeycodeMap.upArrow),
        KeyCap(id: "right", label: "→", scancode: MacKeycodeMap.rightArrow)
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

    private static let shiftedDigitRow: [KeyCap] = [
        KeyCap(id: "!", label: "!", scancode: 0x12, extraModifiers: [.shift]),
        KeyCap(id: "@", label: "@", scancode: 0x13, extraModifiers: [.shift]),
        KeyCap(id: "#", label: "#", scancode: 0x14, extraModifiers: [.shift]),
        KeyCap(id: "$", label: "$", scancode: 0x15, extraModifiers: [.shift]),
        KeyCap(id: "%", label: "%", scancode: 0x17, extraModifiers: [.shift]),
        KeyCap(id: "^", label: "^", scancode: 0x16, extraModifiers: [.shift]),
        KeyCap(id: "&", label: "&", scancode: 0x1A, extraModifiers: [.shift]),
        KeyCap(id: "*", label: "*", scancode: 0x1C, extraModifiers: [.shift]),
        KeyCap(id: "(", label: "(", scancode: 0x19, extraModifiers: [.shift]),
        KeyCap(id: ")", label: ")", scancode: 0x1D, extraModifiers: [.shift])
    ]

    private static let letterBlock = CharacterBlock(
        top: [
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
        ],
        middle: [
            KeyCap(id: "a", label: "A", scancode: MacKeycodeMap.keyA),
            KeyCap(id: "s", label: "S", scancode: MacKeycodeMap.keyS),
            KeyCap(id: "d", label: "D", scancode: MacKeycodeMap.keyD),
            KeyCap(id: "f", label: "F", scancode: MacKeycodeMap.keyF),
            KeyCap(id: "g", label: "G", scancode: MacKeycodeMap.keyG),
            KeyCap(id: "h", label: "H", scancode: MacKeycodeMap.keyH),
            KeyCap(id: "j", label: "J", scancode: 0x26),
            KeyCap(id: "k", label: "K", scancode: 0x28),
            KeyCap(id: "l", label: "L", scancode: 0x25)
        ],
        bottom: [
            KeyCap(id: "z", label: "Z", scancode: MacKeycodeMap.keyZ),
            KeyCap(id: "x", label: "X", scancode: MacKeycodeMap.keyX),
            KeyCap(id: "c", label: "C", scancode: MacKeycodeMap.keyC),
            KeyCap(id: "v", label: "V", scancode: MacKeycodeMap.keyV),
            KeyCap(id: "b", label: "B", scancode: MacKeycodeMap.keyB),
            KeyCap(id: "n", label: "N", scancode: 0x2D),
            KeyCap(id: "m", label: "M", scancode: 0x2E)
        ],
        sizing: .units,
        bottomLeading: .modifier(ModifierKey(modifier: .shift, side: .left)),
        bottomTrailing: []
    )

    private static let punctuationBlock = CharacterBlock(
        top: [
            KeyCap(id: "-", label: "-", scancode: 0x1B),
            KeyCap(id: "=", label: "=", scancode: 0x18),
            KeyCap(id: "[", label: "[", scancode: 0x21),
            KeyCap(id: "]", label: "]", scancode: 0x1E)
        ],
        middle: [
            KeyCap(id: "\\", label: "\\", scancode: 0x2A),
            KeyCap(id: ";", label: ";", scancode: 0x29),
            KeyCap(id: "'", label: "'", scancode: 0x27),
            KeyCap(id: "`", label: "`", scancode: 0x32)
        ],
        bottom: [
            KeyCap(id: ",", label: ",", scancode: 0x2B),
            KeyCap(id: ".", label: ".", scancode: 0x2F),
            KeyCap(id: "/", label: "/", scancode: 0x2C)
        ],
        sizing: .weights,
        bottomLeading: .page(.shiftedSymbols),
        bottomTrailing: [rightShift]
    )

    private static let shiftedPunctuationBlock = CharacterBlock(
        top: [
            KeyCap(id: "_", label: "_", scancode: 0x1B, extraModifiers: [.shift]),
            KeyCap(id: "+", label: "+", scancode: 0x18, extraModifiers: [.shift]),
            KeyCap(id: "{", label: "{", scancode: 0x21, extraModifiers: [.shift]),
            KeyCap(id: "}", label: "}", scancode: 0x1E, extraModifiers: [.shift])
        ],
        middle: [
            KeyCap(id: "|", label: "|", scancode: 0x2A, extraModifiers: [.shift]),
            KeyCap(id: ":", label: ":", scancode: 0x29, extraModifiers: [.shift]),
            KeyCap(id: "\"", label: "\"", scancode: 0x27, extraModifiers: [.shift]),
            KeyCap(id: "~", label: "~", scancode: 0x32, extraModifiers: [.shift])
        ],
        bottom: [
            KeyCap(id: "<", label: "<", scancode: 0x2B, extraModifiers: [.shift]),
            KeyCap(id: ">", label: ">", scancode: 0x2F, extraModifiers: [.shift]),
            KeyCap(id: "?", label: "?", scancode: 0x2C, extraModifiers: [.shift])
        ],
        sizing: .weights,
        bottomLeading: .page(.symbols),
        bottomTrailing: [rightShift]
    )
}
