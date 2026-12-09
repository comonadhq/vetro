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
