import Foundation

public struct ShownText: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case plain
        case space
        case sign
        case mark
    }

    public struct Part: Equatable, Sendable {
        public fileprivate(set) var text: String
        public let kind: Kind
    }

    public struct Line: Equatable, Identifiable, Sendable {
        public let id: Int
        public fileprivate(set) var parts: [Part] = []
        fileprivate var length = 0

        public var spoken: String {
            parts.map { $0.kind == .space ? String(repeating: " ", count: $0.text.count) : $0.text }.joined()
        }

        fileprivate mutating func append(_ text: String, _ kind: Kind) {
            length += text.count
            if parts.last?.kind == kind {
                parts[parts.count - 1].text += text
            } else {
                parts.append(Part(text: text, kind: kind))
            }
        }
    }

    public static let mostInOneLine = 1000
    private static let mostMarksOnALetter = 3
    private static let marksOverALetter: ClosedRange<UInt32> = 0x0334 ... 0x0338
    private static let ownSigns: Set<Unicode.Scalar> = ["·", "↵", "⇥", "⟨", "⟩", "\u{1427}", "\u{A78F}", "\u{12562}"]
    private static let lettersLikeSigns: Set<Unicode.Scalar> = [
        "\u{A78B}", "\u{A78C}", "\u{144A}", "\u{16CC}", "\u{07F4}", "\u{07F5}", "\u{0374}", "\u{1E94B}", "\u{16F51}",
        "\u{16F52}", "\u{1438}", "\u{16B2}", "\u{2D66}", "\u{16AEC}", "\u{1032D}", "\u{1433}", "\u{16F3F}", "\u{01C3}",
        "\u{2D51}", "\u{2CBA}", "\u{2CBB}", "\u{174D}", "\u{2CC6}", "\u{2CC7}", "\u{A778}", "\u{A60C}", "\u{A4F8}",
        "\u{A4FD}", "\u{01C0}", "\u{01C1}"
    ]

    public let lines: [Line]

    public init(_ text: String) {
        var lines = [Line(id: 0)]
        for character in text {
            var marksLeft = Self.takesMarks(character) ? Self.mostMarksOnALetter : 0
            for scalar in character.unicodeScalars {
                let isOnTheLetter = marksLeft > 0 && Self.isSmallMark(scalar)
                marksLeft -= isOnTheLetter ? 1 : 0
                if !isOnTheLetter, lines[lines.count - 1].length >= Self.mostInOneLine {
                    lines.append(Line(id: lines.count))
                }
                let (shown, kind) = isOnTheLetter ? (String(scalar), .plain) : Self.shown(scalar)
                lines[lines.count - 1].append(shown, kind)
                if scalar == "\n" {
                    lines.append(Line(id: lines.count))
                }
            }
        }
        self.lines = lines
    }

    private static func shown(_ scalar: Unicode.Scalar) -> (String, Kind) {
        switch scalar {
        case "\n": ("↵", .mark)
        case "\t": ("⇥", .mark)
        case " ": ("·", .space)
        default:
            if ownSigns.contains(scalar) || isHidden(scalar) || isCombining(scalar) {
                ("⟨U+" + String(format: "%04X", scalar.value) + "⟩", .mark)
            } else {
                (String(scalar), isUnusualSign(scalar) ? .sign : .plain)
            }
        }
    }

    private static func takesMarks(_ character: Character) -> Bool {
        guard let letter = character.unicodeScalars.first, letter.isASCII else {
            return character.unicodeScalars.first.map { !isCombining($0) } ?? false
        }
        let joined = String(character).precomposedStringWithCanonicalMapping.unicodeScalars
        return joined.count == 1 && joined.allSatisfy { !isUnusualSign($0) }
    }

    private static func isSmallMark(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .nonspacingMark && !marksOverALetter.contains(scalar.value)
            && !scalar.properties.isDefaultIgnorableCodePoint
    }

    private static func isCombining(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .privateUse, .unassigned,
             .surrogate:
            true
        default:
            scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}"
        }
    }

    private static func isUnusualSign(_ scalar: Unicode.Scalar) -> Bool {
        guard !scalar.isASCII, !scalar.properties.isEmojiPresentation else {
            return false
        }
        guard !lettersLikeSigns.contains(scalar) else {
            return true
        }
        return switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .nonspacingMark, .spacingMark,
             .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
            false
        case .modifierLetter:
            (0x02B0 ... 0x02FF).contains(scalar.value)
        default:
            true
        }
    }
}
