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

private struct YAMLTargetParseState {
    var inTargets = false
    var targetIndent: Int?
    var currentTarget: String?
    var propertyIndent: Int?
    var dependenciesIndent: Int?
    var graph: [String: TargetDependencies] = [:]
}

extension ThirdPartyNoticeAudit {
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

    static func unquoteYAMLString(_ raw: Substring) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 2,
           (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
           || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    static func parseYAMLMappingLine(_ trimmed: String) -> (key: String, value: String)? {
        var inSingleQuote = false
        var inDoubleQuote = false
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let char = trimmed[index]
            if char == "'", !inDoubleQuote {
                inSingleQuote.toggle()
            } else if char == "\"", !inSingleQuote {
                inDoubleQuote.toggle()
            } else if char == ":", !inSingleQuote, !inDoubleQuote {
                let afterColon = trimmed.index(after: index)
                if afterColon == trimmed.endIndex || trimmed[afterColon].isWhitespace {
                    let key = unquoteYAMLString(trimmed[..<index])
                    let value = unquoteYAMLString(trimmed[afterColon...])
                    return key.isEmpty ? nil : (key, value)
                }
            }
            index = trimmed.index(after: index)
        }
        return nil
    }

    static func extractProjectYAMLPackages(from yaml: String) -> [String: String] {
        var result: [String: String] = [:]
        var inPackages = false
        var packageIndent: Int?
        var currentPackage: String?
        var propertyIndent: Int?

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripYAMLInlineComment(String(rawLine))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            let mapping = parseYAMLMappingLine(trimmed)
            if indent == 0 {
                if mapping?.key == "packages", mapping?.value.isEmpty == true {
                    inPackages = true
                    packageIndent = nil
                    currentPackage = nil
                    propertyIndent = nil
                    continue
                }
                if inPackages {
                    break
                }
            }
            guard inPackages else {
                continue
            }
            if packageIndent == nil, let mapping, mapping.value.isEmpty {
                packageIndent = indent
            }
            if let entryIndent = packageIndent, indent == entryIndent, let mapping, mapping.value.isEmpty {
                currentPackage = mapping.key
                propertyIndent = nil
            } else if let name = currentPackage, let entryIndent = packageIndent, indent > entryIndent {
                if propertyIndent == nil {
                    propertyIndent = indent
                }
                if indent == propertyIndent, let mapping, mapping.key == "url", !mapping.value.isEmpty {
                    result[name] = packageIdentity(from: mapping.value)
                }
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
        var state = YAMLTargetParseState()

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripYAMLInlineComment(String(rawLine))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            if indent == 0 {
                let mapping = parseYAMLMappingLine(trimmed)
                if mapping?.key == "targets", mapping?.value.isEmpty == true {
                    state.inTargets = true
                    state.targetIndent = nil
                    state.currentTarget = nil
                    state.propertyIndent = nil
                    state.dependenciesIndent = nil
                    continue
                }
                if state.inTargets {
                    break
                }
            }
            if state.inTargets {
                handleTargetBodyLine(trimmed: trimmed, indent: indent, state: &state)
            }
        }
        return state.graph
    }

    static func handleTargetBodyLine(trimmed: String, indent: Int, state: inout YAMLTargetParseState) {
        let mapping = parseYAMLMappingLine(trimmed)
        if state.targetIndent == nil, let mapping, mapping.value.isEmpty {
            state.targetIndent = indent
        }
        if let entryIndent = state.targetIndent, indent == entryIndent, let mapping, mapping.value.isEmpty {
            state.currentTarget = mapping.key
            state.propertyIndent = nil
            state.dependenciesIndent = nil
            return
        }
        guard let entryIndent = state.targetIndent, indent > entryIndent, let target = state.currentTarget else {
            return
        }
        if state.propertyIndent == nil {
            state.propertyIndent = indent
        }
        if indent == state.propertyIndent, !trimmed.hasPrefix("-") {
            if let mapping, mapping.key == "dependencies", mapping.value.isEmpty {
                state.dependenciesIndent = indent
            } else {
                state.dependenciesIndent = nil
            }
            return
        }
        if let depsIndent = state.dependenciesIndent,
           indent > depsIndent || (indent == depsIndent && trimmed.hasPrefix("-")) {
            recordDependencyLine(trimmed, for: target, into: &state.graph)
        }
    }

    static func recordDependencyLine(
        _ line: String,
        for target: String,
        into graph: inout [String: TargetDependencies]
    ) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let content: String
        if trimmed == "-" {
            return
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("-\t") {
            content = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else {
            content = trimmed
        }
        guard let mapping = parseYAMLMappingLine(content), !mapping.value.isEmpty else {
            return
        }
        if mapping.key == "package" {
            graph[target, default: TargetDependencies()].packages.insert(mapping.value)
        } else if mapping.key == "target" {
            graph[target, default: TargetDependencies()].targets.insert(mapping.value)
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
