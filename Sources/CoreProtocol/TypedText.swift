public enum TypedText {
    private static let lineBreaks: Set<Unicode.Scalar> = ["\r", "\u{85}", "\u{2028}", "\u{2029}"]
    private static let keyScalars: ClosedRange<Unicode.Scalar> = "\u{F700}" ... "\u{F747}"

    public static func clean(_ text: String) -> String {
        var cleaned = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            defer { previous = scalar }
            if lineBreaks.contains(scalar) {
                cleaned.append("\n")
            } else if scalar == "\n" {
                if previous != "\r" {
                    cleaned.append(scalar)
                }
            } else if scalar == "\t" || !(isControl(scalar) || keyScalars.contains(scalar)) {
                cleaned.append(scalar)
            }
        }
        return String(cleaned)
    }

    public static func deleteUnits(of text: String) -> [String] {
        text.flatMap { character in
            character.unicodeScalars.contains(where: isDeletedAlone)
                ? character.unicodeScalars.map(String.init)
                : [String(character)]
        }
    }

    public static func pieces(of text: String, limit: Int, size: (String) -> Int) -> [String] {
        var pieces: [String] = []
        var current: [String] = []
        var currentSize = 0
        for part in text.flatMap({ parts(of: $0, limit: limit, size: size) }) {
            let partSize = size(part)
            if currentSize + partSize <= limit, !startsLikeAKey(current.first) {
                current.append(part)
                currentSize += partSize
                continue
            }
            var next = [part]
            if startsLikeAKey(part), let letter = current.lastIndex(where: { !startsLikeAKey($0) }), letter > 0,
               current[letter...].reduce(partSize, { $0 + size($1) }) <= limit {
                next = current[letter...] + next
                current.removeSubrange(letter...)
            }
            pieces.append(current.joined())
            current = next
            currentSize = next.reduce(0) { $0 + size($1) }
        }
        return current.isEmpty ? pieces : pieces + [current.joined()]
    }

    private static func parts(of character: Character, limit: Int, size: (String) -> Int) -> [String] {
        let whole = String(character)
        return size(whole) <= limit ? [whole] : character.unicodeScalars.map(String.init).filter { size($0) <= limit }
    }

    private static func isDeletedAlone(_ scalar: Unicode.Scalar) -> Bool {
        ("\u{530}" ... "\u{194F}").contains(scalar) && !("\u{1100}" ... "\u{11FF}").contains(scalar)
    }

    private static func startsLikeAKey(_ part: String?) -> Bool {
        part?.unicodeScalars.first.map(isControl) ?? false
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }
}
