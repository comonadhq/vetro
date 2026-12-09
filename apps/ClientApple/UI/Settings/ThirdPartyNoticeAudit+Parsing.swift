import Foundation

private struct PackageResolvedPinState: Decodable {
    let version: String?
    let revision: String?
}

private struct PackageResolvedPin: Decodable {
    let identity: String
    let state: PackageResolvedPinState
}

private struct PackageResolvedFile: Decodable {
    let pins: [PackageResolvedPin]
}

private struct TargetDependencies {
    var targets: Set<String> = []
    var packages: Set<String> = []
}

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

    static func parseSwiftPackageGraph(
        packageSwiftFiles: [String],
        projectYAML: String,
        packageResolvedJSON: Data?
    ) -> SwiftPackageGraph {
        var directPackages = Set<String>()
        for manifest in packageSwiftFiles {
            directPackages.formUnion(extractRemoteSwiftPackageURLs(from: manifest))
        }
        let projectPackages = extractProjectYAMLPackages(from: projectYAML)
        let clientPackages = extractTransitiveTargetPackages(from: projectYAML, rootTarget: "VetroClient")
        for packageName in clientPackages {
            let identity = projectPackages[packageName] ?? packageName.lowercased()
            directPackages.insert(identity)
        }
        var hostOnlyPackages = Set<String>()
        let hostPackages = extractTransitiveTargetPackages(from: projectYAML, rootTarget: "VetroHost")
        for packageName in hostPackages {
            let identity = projectPackages[packageName] ?? packageName.lowercased()
            if !directPackages.contains(identity) {
                hostOnlyPackages.insert(identity)
            }
        }
        let resolvedPins = packageResolvedJSON.map(parsePackageResolved) ?? [:]
        return SwiftPackageGraph(
            directClientPackages: directPackages,
            hostOnlyDirectPackages: hostOnlyPackages,
            resolvedPins: resolvedPins
        )
    }

    static func parsePackageResolved(_ data: Data) -> [String: String] {
        guard let decoded = try? JSONDecoder().decode(PackageResolvedFile.self, from: data) else {
            return [:]
        }
        var pins: [String: String] = [:]
        for pin in decoded.pins {
            let identity = pin.identity.lowercased()
            let versionOrRevision = pin.state.version ?? pin.state.revision ?? ""
            if !identity.isEmpty, !versionOrRevision.isEmpty {
                pins[identity] = versionOrRevision
            }
        }
        return pins
    }

    static func extractHTTPURLs(from text: String) -> [String] {
        let pattern = #"https?://[^\s\)\]>"]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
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
        var value = ""
        while index < line.endIndex {
            let char = line[index]
            index = line.index(after: index)
            if char == quote {
                break
            }
            if quote == "\"", char == "\\", index < line.endIndex {
                value.append(line[index])
                index = line.index(after: index)
            } else {
                value.append(char)
            }
        }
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

    static func extractRemoteSwiftPackageURLs(from manifest: String) -> Set<String> {
        let pattern = #"\.package\s*\([^)]*url:\s*"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(manifest.startIndex ..< manifest.endIndex, in: manifest)
        var identities = Set<String>()
        for match in regex.matches(in: manifest, range: range) {
            guard match.numberOfRanges > 1, let captureRange = Range(match.range(at: 1), in: manifest) else {
                continue
            }
            let urlString = String(manifest[captureRange])
            identities.insert(packageIdentity(from: urlString))
        }
        return identities
    }

    static func stripYAMLInlineComment(_ line: String) -> String {
        var inSingleQuote = false
        var inDoubleQuote = false
        var previousWasWhitespace = true
        var result = ""
        for character in line {
            if character == "'", !inDoubleQuote {
                inSingleQuote.toggle()
            } else if character == "\"", !inSingleQuote {
                inDoubleQuote.toggle()
            } else if character == "#", !inSingleQuote, !inDoubleQuote, previousWasWhitespace {
                break
            }
            result.append(character)
            previousWasWhitespace = character.isWhitespace
        }
        return result
    }

    static func unquoteYAMLKey(_ rawKey: Substring) -> String {
        rawKey.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    static func extractProjectYAMLPackages(from yaml: String) -> [String: String] {
        var result: [String: String] = [:]
        var inPackages = false
        var packageIndent: Int?
        var currentPackage: String?

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripYAMLInlineComment(String(rawLine))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            if indent == 0, trimmed == "packages:" {
                inPackages = true
                packageIndent = nil
                currentPackage = nil
                continue
            }
            if inPackages, indent == 0 {
                break
            }
            guard inPackages else {
                continue
            }
            if packageIndent == nil, trimmed.hasSuffix(":") {
                packageIndent = indent
            }
            if let entryIndent = packageIndent, indent == entryIndent, trimmed.hasSuffix(":") {
                currentPackage = unquoteYAMLKey(trimmed.dropLast())
            } else if let name = currentPackage, let entryIndent = packageIndent,
                      indent > entryIndent, trimmed.hasPrefix("url:") {
                let rawURL = trimmed
                    .dropFirst(4)
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                result[name] = packageIdentity(from: rawURL)
            }
        }
        return result
    }

    static func extractTransitiveTargetPackages(from yaml: String, rootTarget: String) -> Set<String> {
        let graph = parseTargetDependencyGraph(from: yaml)
        var visited = Set<String>()
        var queue = [rootTarget]
        var packages = Set<String>()

        while let current = queue.popLast() {
            guard visited.insert(current).inserted, let deps = graph[current] else {
                continue
            }
            packages.formUnion(deps.packages)
            for nextTarget in deps.targets {
                let normalized = nextTarget.replacingOccurrences(of: "_iOS", with: "")
                    .replacingOccurrences(of: "_macOS", with: "")
                    .replacingOccurrences(of: "_${platform}", with: "")
                if !visited.contains(normalized) {
                    queue.append(normalized)
                }
            }
        }
        return packages
    }

    static func parseTargetDependencyGraph(from yaml: String) -> [String: TargetDependencies] {
        var graph: [String: TargetDependencies] = [:]
        var inTargets = false
        var targetIndent: Int?
        var currentTarget: String?
        var dependenciesIndent: Int?

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripYAMLInlineComment(String(rawLine))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            if indent == 0, trimmed == "targets:" {
                inTargets = true
                targetIndent = nil
                currentTarget = nil
                dependenciesIndent = nil
                continue
            }
            if inTargets, indent == 0 {
                break
            }
            guard inTargets else {
                continue
            }
            if targetIndent == nil, trimmed.hasSuffix(":") {
                targetIndent = indent
            }
            if let entryIndent = targetIndent, indent == entryIndent, trimmed.hasSuffix(":") {
                currentTarget = unquoteYAMLKey(trimmed.dropLast())
                dependenciesIndent = nil
            } else if let entryIndent = targetIndent, indent > entryIndent, trimmed == "dependencies:" {
                dependenciesIndent = indent
            } else if let depsIndent = dependenciesIndent,
                      indent < depsIndent || (indent == depsIndent && !trimmed.hasPrefix("-")) {
                dependenciesIndent = nil
            } else if dependenciesIndent != nil, let target = currentTarget {
                recordDependencyLine(trimmed, for: target, into: &graph)
            }
        }
        return graph
    }

    static func recordDependencyLine(
        _ line: String,
        for target: String,
        into graph: inout [String: TargetDependencies]
    ) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let quotes = CharacterSet(charactersIn: "\"'")
        if trimmed.hasPrefix("- package:") {
            let name = trimmed.dropFirst("- package:".count)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: quotes)
            if !name.isEmpty {
                graph[target, default: TargetDependencies()].packages.insert(name)
            }
        } else if trimmed.hasPrefix("- target:") {
            let name = trimmed.dropFirst("- target:".count)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: quotes)
            if !name.isEmpty {
                graph[target, default: TargetDependencies()].targets.insert(name)
            }
        }
    }

    static func packageIdentity(from urlString: String) -> String {
        let trimmed = urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lastComponent = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        if lastComponent.lowercased().hasSuffix(".git") {
            return String(lastComponent.dropLast(4)).lowercased()
        }
        return lastComponent.lowercased()
    }
}
