import CoreProtocol

enum PhoneKeyboardEffect: Equatable, Sendable {
    case delete(count: Int)
    case type(String)
    case pressReturn
}

struct PhoneKeyboardText: Equatable, Sendable {
    static let neutralStart = ", "

    private(set) var textOnMac = Self.neutralStart
    private(set) var waitingSyllable = ""

    var isAtStart: Bool {
        textOnMac == Self.neutralStart && waitingSyllable.isEmpty
    }

    mutating func settle(_ text: String, isFinished: Bool = false) -> [PhoneKeyboardEffect] {
        waitingSyllable = isFinished ? "" : Self.openSyllable(of: text, after: textOnMac)
        let settled = String(text.dropLast(waitingSyllable.count))
        let old = TypedText.deleteUnits(of: textOnMac)
        let new = TypedText.deleteUnits(of: settled)
        let kept = zip(old, new).prefix { $0 == $1 }.count
        let removed = old.count - kept
        let added = new.dropFirst(kept).joined()
        textOnMac = settled
        return (removed > 0 ? [.delete(count: removed)] : []) + Self.typing(added)
    }

    mutating func startAgain() {
        self = Self()
    }

    private static func openSyllable(of text: String, after textOnMac: String) -> String {
        guard let last = text.last, !textOnMac.hasPrefix(text), last.unicodeScalars.allSatisfy(isKorean) else {
            return ""
        }
        return String(last)
    }

    private static func isKorean(_ scalar: Unicode.Scalar) -> Bool {
        ("\u{AC00}" ... "\u{D7A3}").contains(scalar)
            || ("\u{3131}" ... "\u{318E}").contains(scalar)
            || ("\u{1100}" ... "\u{11FF}").contains(scalar)
    }

    private static func typing(_ added: String) -> [PhoneKeyboardEffect] {
        let endsWithReturn = added.last == "\n"
        let body = endsWithReturn ? String(added.dropLast()) : added
        guard !body.contains("\n") else {
            return [.type(added)]
        }
        return (body.isEmpty ? [] : [.type(body)]) + (endsWithReturn ? [.pressReturn] : [])
    }
}
