import Foundation

private enum YAMLCommentPhase {
    case expectingKeyOrItem
    case inPlainKey
    case afterQuotedKey
    case expectingValue
    case inPlainValue
    case afterQuotedValue
}

private struct YAMLCommentScanState {
    var quote: UnicodeScalar?
    var phase: YAMLCommentPhase = .expectingKeyOrItem
    var result = ""
}

extension ThirdPartyNoticeAudit {
    static func stripYAMLInlineComment(_ line: String) -> String {
        let scalars = line.unicodeScalars
        var index = scalars.startIndex
        var state = YAMLCommentScanState()
        var previousWasWhitespace = true
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if let activeQuote = state.quote {
                index = advanceQuotedYAMLCommentScan(in: scalars, from: index, activeQuote: activeQuote, state: &state)
            } else if let next = advancePlainYAMLCommentScan(
                in: scalars,
                from: index,
                previousWasWhitespace: previousWasWhitespace,
                state: &state
            ) {
                index = next
            } else {
                break
            }
            previousWasWhitespace = scalar.properties.isWhitespace
        }
        return state.result
    }

    static func parseYAMLMappingLine(_ trimmed: String) -> (key: String, value: String)? {
        let scalars = trimmed.unicodeScalars
        var index = scalars.startIndex
        guard index < scalars.endIndex else {
            return nil
        }
        let key: String
        if scalars[index] == "\"" || scalars[index] == "'" {
            let decoded = scalars[index] == "\""
                ? readYAMLDoubleQuoted(in: scalars, from: &index)
                : readYAMLSingleQuoted(in: scalars, from: &index)
            guard let decoded else {
                return nil
            }
            key = decoded
            while index < scalars.endIndex, scalars[index].properties.isWhitespace {
                index = scalars.index(after: index)
            }
            guard index < scalars.endIndex, scalars[index] == ":" else {
                return nil
            }
            index = scalars.index(after: index)
            if index < scalars.endIndex, !scalars[index].properties.isWhitespace {
                return nil
            }
        } else {
            guard let plainKey = readPlainYAMLKey(in: scalars, from: &index) else {
                return nil
            }
            key = plainKey
        }
        guard !key.isEmpty else {
            return nil
        }
        let rawValue = String(scalars[index...]).trimmingCharacters(in: .whitespaces)
        return (key, decodeYAMLScalar(rawValue))
    }
}

private extension ThirdPartyNoticeAudit {
    static func advancePlainYAMLCommentScan(
        in scalars: String.UnicodeScalarView,
        from index: String.UnicodeScalarView.Index,
        previousWasWhitespace: Bool,
        state: inout YAMLCommentScanState
    ) -> String.UnicodeScalarView.Index? {
        let scalar = scalars[index]
        if scalar == "#", previousWasWhitespace {
            return nil
        }
        let nextIndex = scalars.index(after: index)
        let followedBySpaceOrEnd = nextIndex == scalars.endIndex || scalars[nextIndex].properties.isWhitespace
        switch state.phase {
        case .expectingKeyOrItem:
            if scalar == "'" || scalar == "\"" {
                state.quote = scalar
                state.phase = .afterQuotedKey
            } else if !scalar.properties.isWhitespace, !(scalar == "-" && followedBySpaceOrEnd) {
                state.phase = .inPlainKey
            }
        case .inPlainKey, .afterQuotedKey:
            if scalar == ":", followedBySpaceOrEnd {
                state.phase = .expectingValue
            }
        case .expectingValue:
            if scalar == "'" || scalar == "\"" {
                state.quote = scalar
                state.phase = .afterQuotedValue
            } else if !scalar.properties.isWhitespace {
                state.phase = .inPlainValue
            }
        case .inPlainValue, .afterQuotedValue:
            break
        }
        state.result.unicodeScalars.append(scalar)
        return nextIndex
    }

    static func advanceQuotedYAMLCommentScan(
        in scalars: String.UnicodeScalarView,
        from index: String.UnicodeScalarView.Index,
        activeQuote: UnicodeScalar,
        state: inout YAMLCommentScanState
    ) -> String.UnicodeScalarView.Index {
        let scalar = scalars[index]
        let nextIndex = scalars.index(after: index)
        state.result.unicodeScalars.append(scalar)
        if activeQuote == "'", scalar == "'", nextIndex < scalars.endIndex, scalars[nextIndex] == "'" {
            state.result.unicodeScalars.append(scalars[nextIndex])
            return scalars.index(after: nextIndex)
        }
        if activeQuote == "\"", scalar == "\\", nextIndex < scalars.endIndex {
            state.result.unicodeScalars.append(scalars[nextIndex])
            return scalars.index(after: nextIndex)
        }
        if scalar == activeQuote {
            state.quote = nil
        }
        return nextIndex
    }

    static func readPlainYAMLKey(
        in scalars: String.UnicodeScalarView,
        from index: inout String.UnicodeScalarView.Index
    ) -> String? {
        let start = index
        while index < scalars.endIndex {
            let nextIndex = scalars.index(after: index)
            if scalars[index] == ":", nextIndex == scalars.endIndex || scalars[nextIndex].properties.isWhitespace {
                let key = String(scalars[start ..< index]).trimmingCharacters(in: .whitespaces)
                index = nextIndex
                return key
            }
            index = nextIndex
        }
        return nil
    }

    static func decodeYAMLScalar(_ raw: String) -> String {
        let scalars = raw.unicodeScalars
        guard let firstScalar = scalars.first else {
            return ""
        }
        var index = scalars.startIndex
        if firstScalar == "\"" {
            if let decoded = readYAMLDoubleQuoted(in: scalars, from: &index), index == scalars.endIndex {
                return decoded
            }
            return raw
        }
        if firstScalar == "'" {
            if let decoded = readYAMLSingleQuoted(in: scalars, from: &index), index == scalars.endIndex {
                return decoded
            }
            return raw
        }
        return raw
    }

    static func readYAMLSingleQuoted(
        in scalars: String.UnicodeScalarView,
        from index: inout String.UnicodeScalarView.Index
    ) -> String? {
        index = scalars.index(after: index)
        var result = ""
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let nextIndex = scalars.index(after: index)
            if scalar == "'" {
                if nextIndex < scalars.endIndex, scalars[nextIndex] == "'" {
                    result.unicodeScalars.append("'")
                    index = scalars.index(after: nextIndex)
                    continue
                }
                index = nextIndex
                return result
            }
            result.unicodeScalars.append(scalar)
            index = nextIndex
        }
        return nil
    }

    static func readYAMLDoubleQuoted(
        in scalars: String.UnicodeScalarView,
        from index: inout String.UnicodeScalarView.Index
    ) -> String? {
        index = scalars.index(after: index)
        var result = ""
        while index < scalars.endIndex {
            let scalar = scalars[index]
            index = scalars.index(after: index)
            if scalar == "\"" {
                return result
            }
            if scalar == "\\", index < scalars.endIndex {
                appendDecodedYAMLEscape(in: scalars, from: &index, to: &result)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return nil
    }

    static func appendDecodedYAMLEscape(
        in scalars: String.UnicodeScalarView,
        from index: inout String.UnicodeScalarView.Index,
        to result: inout String
    ) {
        let esc = scalars[index]
        index = scalars.index(after: index)
        if let simple = simpleYAMLEscapes[esc] {
            result.unicodeScalars.append(simple)
            return
        }
        let hexCount: Int? = esc == "x" ? 2 : esc == "u" ? 4 : esc == "U" ? 8 : nil
        if let hexCount, let decoded = readYAMLHexScalar(in: scalars, from: &index, count: hexCount) {
            result.unicodeScalars.append(decoded)
        } else {
            result.unicodeScalars.append(esc)
        }
    }

    static let simpleYAMLEscapes: [UnicodeScalar: UnicodeScalar] = [
        "0": "\u{0000}", "a": "\u{0007}", "b": "\u{0008}", "t": "\u{0009}", "\t": "\u{0009}",
        "n": "\u{000A}", "v": "\u{000B}", "f": "\u{000C}", "r": "\u{000D}", "e": "\u{001B}",
        " ": " ", "\"": "\"", "/": "/", "\\": "\\",
        "N": "\u{0085}", "_": "\u{00A0}", "L": "\u{2028}", "P": "\u{2029}"
    ]

    static func readYAMLHexScalar(
        in scalars: String.UnicodeScalarView,
        from index: inout String.UnicodeScalarView.Index,
        count: Int
    ) -> UnicodeScalar? {
        var digits = ""
        var cursor = index
        for _ in 0 ..< count {
            guard cursor < scalars.endIndex else {
                return nil
            }
            digits.append(Character(scalars[cursor]))
            cursor = scalars.index(after: cursor)
        }
        guard let codePoint = UInt32(digits, radix: 16), let scalar = UnicodeScalar(codePoint) else {
            return nil
        }
        index = cursor
        return scalar
    }
}
