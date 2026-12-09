import Foundation

private enum GoModBlock {
    case none
    case require
    case replace
}

private struct GoModReplaceKey: Hashable {
    let path: String
    let version: String
}

private struct GoModRequire: Hashable {
    let path: String
    let version: String
}

private struct GoModReplaceRule {
    let oldPath: String
    let oldVersion: String?
    let newPath: String
    let newVersion: String?
}

private struct GoModParseState {
    var goVersion: String?
    var requires: [GoModRequire] = []
    var replacements: [GoModReplaceRule] = []
    var block: GoModBlock = .none
}

extension ThirdPartyNoticeAudit {
    static func parseGoMod(_ contents: String) -> ParsedGoMod {
        var state = GoModParseState()

        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let fields = tokenizeGoModLine(rawLine)
            guard let first = fields.first else {
                continue
            }
            if state.block != .none {
                handleGoModBlockLine(first: first, fields: fields, state: &state)
            } else {
                handleGoModTopLevelLine(first: first, fields: fields, state: &state)
            }
        }
        let resolved = applyGoReplacements(state.replacements, to: state.requires)
        return ParsedGoMod(
            goVersion: state.goVersion,
            modules: resolved.modules,
            versionConflicts: resolved.versionConflicts
        )
    }

    private static func handleGoModBlockLine(
        first: String,
        fields: [String],
        state: inout GoModParseState
    ) {
        if first == ")" {
            state.block = .none
            return
        }
        switch state.block {
        case .require:
            recordGoRequireFields(fields, into: &state.requires)
        case .replace:
            if let rule = parseGoReplaceFields(fields) {
                state.replacements.append(rule)
            }
        case .none:
            break
        }
    }

    private static func handleGoModTopLevelLine(
        first: String,
        fields: [String],
        state: inout GoModParseState
    ) {
        switch first {
        case "go":
            if fields.count >= 2 {
                state.goVersion = fields[1]
            }
        case "require":
            if fields.count >= 2, fields[1] == "(" {
                state.block = .require
            } else {
                recordGoRequireFields(Array(fields.dropFirst()), into: &state.requires)
            }
        case "replace":
            if fields.count >= 2, fields[1] == "(" {
                state.block = .replace
            } else if let rule = parseGoReplaceFields(Array(fields.dropFirst())) {
                state.replacements.append(rule)
            }
        default:
            break
        }
    }
}

private extension ThirdPartyNoticeAudit {
    static func tokenizeGoModLine(_ rawLine: Substring) -> [String] {
        let scalars = rawLine.unicodeScalars
        var tokens: [String] = []
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar.properties.isWhitespace {
                index = scalars.index(after: index)
                continue
            }
            let nextIndex = scalars.index(after: index)
            if scalar == "/", nextIndex < scalars.endIndex, scalars[nextIndex] == "/" {
                break
            }
            if scalar == "(" || scalar == ")" {
                tokens.append(String(scalar))
                index = nextIndex
            } else if scalar == "\"" || scalar == "`" {
                tokens.append(readQuotedGoModToken(in: scalars, from: &index, quote: scalar))
            } else {
                tokens.append(readBareGoModToken(in: scalars, from: &index))
            }
        }
        return tokens
    }

    static func readQuotedGoModToken(
        in scalars: Substring.UnicodeScalarView,
        from index: inout Substring.UnicodeScalarView.Index,
        quote: UnicodeScalar
    ) -> String {
        index = scalars.index(after: index)
        if quote == "`" {
            let start = index
            while index < scalars.endIndex, scalars[index] != "`" {
                index = scalars.index(after: index)
            }
            let token = String(scalars[start ..< index])
            if index < scalars.endIndex {
                index = scalars.index(after: index)
            }
            return token
        }
        var bytes: [UInt8] = []
        while index < scalars.endIndex {
            let scalar = scalars[index]
            index = scalars.index(after: index)
            if scalar == "\"" {
                break
            }
            if scalar == "\\", index < scalars.endIndex {
                appendDecodedGoEscape(in: scalars, from: &index, to: &bytes)
            } else {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        }
        return decodeGoBytes(bytes)
    }

    static func decodeGoBytes(_ bytes: [UInt8]) -> String {
        if let utf8 = String(bytes: bytes, encoding: .utf8) {
            return utf8
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return "\u{0000}bytes:\(hex)"
    }

    static func appendDecodedGoEscape(
        in scalars: Substring.UnicodeScalarView,
        from index: inout Substring.UnicodeScalarView.Index,
        to bytes: inout [UInt8]
    ) {
        let esc = scalars[index]
        index = scalars.index(after: index)
        if let simpleByte = simpleGoEscapeByte(esc) {
            bytes.append(simpleByte)
            return
        }
        switch esc {
        case "x":
            if let value = readFixedRadixDigits(in: scalars, from: &index, count: 2, radix: 16),
               let byte = UInt8(exactly: value) {
                bytes.append(byte)
            }
        case "u":
            if let value = readFixedRadixDigits(in: scalars, from: &index, count: 4, radix: 16),
               let scalar = UnicodeScalar(value) {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        case "U":
            if let value = readFixedRadixDigits(in: scalars, from: &index, count: 8, radix: 16),
               let scalar = UnicodeScalar(value) {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        case "0" ... "7":
            if let rest = readFixedRadixDigits(in: scalars, from: &index, count: 2, radix: 8),
               let firstDigit = UInt32(String(esc), radix: 8),
               let byte = UInt8(exactly: (firstDigit << 6) | rest) {
                bytes.append(byte)
            }
        default:
            bytes.append(contentsOf: String(esc).utf8)
        }
    }

    static func simpleGoEscapeByte(_ scalar: UnicodeScalar) -> UInt8? {
        switch scalar {
        case "a": 0x07
        case "b": 0x08
        case "f": 0x0C
        case "n": 0x0A
        case "r": 0x0D
        case "t": 0x09
        case "v": 0x0B
        case "\\": 0x5C
        case "\"": 0x22
        default: nil
        }
    }

    static func readFixedRadixDigits(
        in scalars: Substring.UnicodeScalarView,
        from index: inout Substring.UnicodeScalarView.Index,
        count: Int,
        radix: Int
    ) -> UInt32? {
        var digits = ""
        var cursor = index
        for _ in 0 ..< count {
            guard cursor < scalars.endIndex else {
                return nil
            }
            digits.append(Character(scalars[cursor]))
            cursor = scalars.index(after: cursor)
        }
        guard let value = UInt32(digits, radix: radix) else {
            return nil
        }
        index = cursor
        return value
    }

    static func readBareGoModToken(
        in scalars: Substring.UnicodeScalarView,
        from index: inout Substring.UnicodeScalarView.Index
    ) -> String {
        let start = index
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar.properties.isWhitespace || scalar == "(" || scalar == ")" {
                break
            }
            let nextIndex = scalars.index(after: index)
            if scalar == "/", nextIndex < scalars.endIndex, scalars[nextIndex] == "/" {
                break
            }
            index = nextIndex
        }
        return String(scalars[start ..< index])
    }

    static func recordGoRequireFields(_ fields: [String], into requires: inout [GoModRequire]) {
        guard fields.count >= 2, fields[0] != selfGoModulePath else {
            return
        }
        requires.append(GoModRequire(path: fields[0], version: fields[1]))
    }

    static func parseGoReplaceFields(_ fields: [String]) -> GoModReplaceRule? {
        guard let arrowIndex = fields.firstIndex(of: "=>") else {
            return nil
        }
        let lhs = Array(fields[..<arrowIndex])
        let rhs = Array(fields[(arrowIndex + 1)...])
        guard let oldPath = lhs.first, let newPath = rhs.first else {
            return nil
        }
        let oldVersion = lhs.count >= 2 ? lhs[1] : nil
        let newVersion = rhs.count >= 2 ? rhs[1] : nil
        return GoModReplaceRule(oldPath: oldPath, oldVersion: oldVersion, newPath: newPath, newVersion: newVersion)
    }

    static func applyGoReplacements(
        _ replacements: [GoModReplaceRule],
        to requires: [GoModRequire]
    ) -> (modules: [String: String], versionConflicts: [String: [String]]) {
        var exactReplaces: [GoModReplaceKey: GoModReplaceRule] = [:]
        var wildcardReplaces: [String: GoModReplaceRule] = [:]
        for rule in replacements {
            if let oldVersion = rule.oldVersion {
                exactReplaces[GoModReplaceKey(path: rule.oldPath, version: oldVersion)] = rule
            } else {
                wildcardReplaces[rule.oldPath] = rule
            }
        }
        let sortedRequires = requires.sorted { lhs, rhs in
            lhs.path != rhs.path ? lhs.path < rhs.path : lhs.version < rhs.version
        }
        var versionsByPath: [String: Set<String>] = [:]
        for req in sortedRequires {
            let exactKey = GoModReplaceKey(path: req.path, version: req.version)
            let effectivePath: String
            let effectiveVersion: String
            if let rule = exactReplaces[exactKey] ?? wildcardReplaces[req.path] {
                if rule.newPath == selfGoModulePath {
                    continue
                }
                effectivePath = rule.newPath
                effectiveVersion = rule.newVersion ?? req.version
            } else {
                effectivePath = req.path
                effectiveVersion = req.version
            }
            versionsByPath[effectivePath, default: []].insert(effectiveVersion)
        }
        var resolved: [String: String] = [:]
        var conflicts: [String: [String]] = [:]
        for modulePath in versionsByPath.keys.sorted() {
            let versions = versionsByPath[modulePath, default: []].sorted()
            if versions.count > 1 {
                conflicts[modulePath] = versions
            } else if let onlyVersion = versions.first {
                resolved[modulePath] = onlyVersion
            }
        }
        return (resolved, conflicts)
    }
}
