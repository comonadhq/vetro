import CoreProtocol

public struct MacKeyPress: Hashable, Sendable {
    public let scancode: UInt16
    public let modifiers: KeyModifiers
    public let isDeadKey: Bool

    public init(scancode: UInt16, modifiers: KeyModifiers, isDeadKey: Bool = false) {
        self.scancode = scancode
        self.modifiers = modifiers
        self.isDeadKey = isDeadKey
    }
}

struct SignKey: Equatable, Sendable {
    let sign: UnicodeScalar
    let press: MacKeyPress
}

public struct MacKeyLayout: Equatable, Sendable {
    private typealias Signs = [UnicodeScalar: MacKeyPress]

    private static let letters = USKeyLabel.scancodes.compactMap(USKeyLabel.init).filter(\.isLetter).map(\.plain)

    private let typing: Signs
    private let control: Signs
    private let command: Signs

    public init() {
        self.init { _ in [] }
    }

    init(keys: (KeyModifiers) -> [SignKey]) {
        let typed = Self.firstKeys([[], .shift, .option, [.shift, .option]].flatMap(keys))
        let withCommand = Self.firstKeys(keys(.command).filter { !$0.press.isDeadKey })
        let hasCommandLetters = Self.letters.contains { letter in
            withCommand[letter].map { $0.scancode != typed[letter]?.scancode } ?? false
        }
        let withShift = hasCommandLetters ? Self.firstKeys(keys([.command, .shift])) : [:]
        command = [withCommand, withShift, typed].reduce(into: [:]) { all, next in
            all.merge(next) { first, _ in first }
        }
        control = hasCommandLetters ? command : typed
        typing = typed["a"]?.modifiers.isEmpty == true ? typed : [:]
    }

    private static func firstKeys(_ keys: [SignKey]) -> Signs {
        let liveFirst = keys.filter { !$0.press.isDeadKey } + keys.filter(\.press.isDeadKey)
        return Dictionary(liveFirst.map { ($0.sign, $0.press) }) { first, _ in first }
    }

    public func press(ofLabel scancode: UInt16, with modifiers: KeyModifiers) -> MacKeyPress {
        let isShortcut = !modifiers.isDisjoint(with: [.command, .control])
        guard let label = USKeyLabel(scancode: scancode),
              let (key, held) = isShortcut
              ? shortcutKey(for: label, with: modifiers)
              : typingKey(for: label, with: modifiers)
        else {
            return MacKeyPress(scancode: scancode, modifiers: modifiers)
        }
        return MacKeyPress(
            scancode: key.scancode,
            modifiers: held.union(key.modifiers),
            isDeadKey: key.isDeadKey && !isShortcut && !modifiers.contains(.option)
        )
    }

    private func typingKey(for label: USKeyLabel, with modifiers: KeyModifiers) -> (MacKeyPress, KeyModifiers)? {
        let sign = modifiers.contains(.shift) ? label.shifted : label.plain
        return typing[sign].map { ($0, modifiers.subtracting(.shift)) }
    }

    private func shortcutKey(for label: USKeyLabel, with modifiers: KeyModifiers) -> (MacKeyPress, KeyModifiers)? {
        let signs = modifiers.contains(.command) ? command : control
        let isMark = !label.isLetter && !label.isDigit
        if isMark, modifiers.contains(.shift), let key = signs[label.shifted], !key.modifiers.contains(.option) {
            return (key, modifiers.subtracting(.shift))
        }
        guard let key = signs[label.plain] else {
            return nil
        }
        let isSpaceNumber = label.isDigit && !modifiers.contains(.command)
        return (isSpaceNumber ? MacKeyPress(scancode: key.scancode, modifiers: []) : key, modifiers)
    }

    public func zoomPress(isIn: Bool) -> MacKeyPress {
        guard isIn else {
            return press(ofLabel: HeldInputTracker.zoomOutScancode, with: .command)
        }
        let equals = press(ofLabel: HeldInputTracker.zoomInScancode, with: .command)
        let plus = press(ofLabel: HeldInputTracker.zoomInScancode, with: [.command, .shift])
        return equals.modifiers.isStrictSubset(of: plus.modifiers) ? equals : plus
    }
}
