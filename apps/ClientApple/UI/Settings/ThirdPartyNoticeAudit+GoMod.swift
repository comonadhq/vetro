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
        var tokens: [String] = []
        var index = rawLine.startIndex
        while index < rawLine.endIndex {
            let char = rawLine[index]
            if char.isWhitespace {
                index = rawLine.index(after: index)
                continue
            }
            let nextIndex = rawLine.index(after: index)
            if char == "/", nextIndex < rawLine.endIndex, rawLine[nextIndex] == "/" {
                break
            }
            if char == "(" || char == ")" {
                tokens.append(String(char))
                index = nextIndex
            } else if char == "\"" || char == "`" {
                tokens.append(readQuotedGoModToken(in: rawLine, from: &index, quote: char))
            } else {
                tokens.append(readBareGoModToken(in: rawLine, from: &index))
            }
        }
        return tokens
    }

    static func readQuotedGoModToken(
        in line: Substring,
        from index: inout Substring.Index,
        quote: Character
    ) -> String {
        index = line.index(after: index)
        if quote == "`" {
            let start = index
            while index < line.endIndex, line[index] != "`" {
                index = line.index(after: index)
            }
            let token = String(line[start ..< index])
            if index < line.endIndex {
                index = line.index(after: index)
            }
            return token
        }
        var bytes: [UInt8] = []
        while index < line.endIndex {
            let char = line[index]
            index = line.index(after: index)
            if char == "\"" {
                break
            }
            if char == "\\", index < line.endIndex {
                appendDecodedGoEscape(in: line, from: &index, to: &bytes)
            } else {
                bytes.append(contentsOf: String(char).utf8)
            }
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    static func appendDecodedGoEscape(
        in line: Substring,
        from index: inout Substring.Index,
        to bytes: inout [UInt8]
    ) {
        let esc = line[index]
        index = line.index(after: index)
        if let simpleByte = simpleGoEscapeByte(esc) {
            bytes.append(simpleByte)
            return
        }
        switch esc {
        case "x":
            if let value = readFixedRadixDigits(in: line, from: &index, count: 2, radix: 16),
               let byte = UInt8(exactly: value) {
                bytes.append(byte)
            }
        case "u":
            if let value = readFixedRadixDigits(in: line, from: &index, count: 4, radix: 16),
               let scalar = UnicodeScalar(value) {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        case "U":
            if let value = readFixedRadixDigits(in: line, from: &index, count: 8, radix: 16),
               let scalar = UnicodeScalar(value) {
                bytes.append(contentsOf: String(scalar).utf8)
            }
        case "0" ... "7":
            if let rest = readFixedRadixDigits(in: line, from: &index, count: 2, radix: 8),
               let firstDigit = UInt32(String(esc), radix: 8),
               let byte = UInt8(exactly: (firstDigit << 6) | rest) {
                bytes.append(byte)
            }
        default:
            bytes.append(contentsOf: String(esc).utf8)
        }
    }

    static func simpleGoEscapeByte(_ char: Character) -> UInt8? {
        switch char {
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
        in line: Substring,
        from index: inout Substring.Index,
        count: Int,
        radix: Int
    ) -> UInt32? {
        var digits = ""
        var cursor = index
        for _ in 0 ..< count {
            guard cursor < line.endIndex else {
                return nil
            }
            digits.append(line[cursor])
            cursor = line.index(after: cursor)
        }
        guard let value = UInt32(digits, radix: radix) else {
            return nil
        }
        index = cursor
        return value
    }

    static func readBareGoModToken(in line: Substring, from index: inout Substring.Index) -> String {
        let start = index
        while index < line.endIndex {
            let char = line[index]
            if char.isWhitespace || char == "(" || char == ")" {
                break
            }
            let nextIndex = line.index(after: index)
            if char == "/", nextIndex < line.endIndex, line[nextIndex] == "/" {
                break
            }
            index = nextIndex
        }
        return String(line[start ..< index])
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
