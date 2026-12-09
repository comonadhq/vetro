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
    static func parseGoMod(_ contents: String) -> (goVersion: String?, modules: [String: String]) {
        var goVersion: String?
        var modules: [String: String] = [:]
        var inRequireBlock = false

        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let withoutComment = rawLine.split(separator: "//", maxSplits: 1).first ?? ""
            let line = withoutComment.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                continue
            }
            if line.hasPrefix("go ") {
                goVersion = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line == "require (" {
                inRequireBlock = true
                continue
            }
            if inRequireBlock {
                if line == ")" {
                    inRequireBlock = false
                    continue
                }
                recordGoRequire(line, into: &modules)
                continue
            }
            if line.hasPrefix("require ") {
                recordGoRequire(String(line.dropFirst(8)), into: &modules)
            }
        }
        return (goVersion, modules)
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
        let resolvedPins = packageResolvedJSON.map(parsePackageResolved) ?? [:]
        return SwiftPackageGraph(directClientPackages: directPackages, resolvedPins: resolvedPins)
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
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }
}

private extension ThirdPartyNoticeAudit {
    static func recordGoRequire(_ line: String, into modules: inout [String: String]) {
        let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 2, fields[0] != selfGoModulePath else {
            return
        }
        modules[fields[0]] = fields[1]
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

    static func extractProjectYAMLPackages(from yaml: String) -> [String: String] {
        var result: [String: String] = [:]
        var inPackages = false
        var currentPackage: String?

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line == "packages:" {
                inPackages = true
                currentPackage = nil
                continue
            }
            if inPackages, !line.isEmpty, !line.hasPrefix(" ") {
                break
            }
            guard inPackages else {
                continue
            }
            if line.hasPrefix("  "), !line.hasPrefix("    "), line.trimmingCharacters(in: .whitespaces).hasSuffix(":") {
                currentPackage = String(line.trimmingCharacters(in: .whitespaces).dropLast())
            } else if let name = currentPackage,
                      line.trimmingCharacters(in: .whitespaces).hasPrefix("url:") {
                let rawURL = line.trimmingCharacters(in: .whitespaces)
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
        var currentTarget: String?
        var inDependencies = false

        for rawLine in yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line == "targets:" {
                inTargets = true
                currentTarget = nil
                inDependencies = false
                continue
            }
            if inTargets, !line.isEmpty, !line.hasPrefix(" ") {
                break
            }
            guard inTargets else {
                continue
            }
            if line.hasPrefix("  "), !line.hasPrefix("    "), line.trimmingCharacters(in: .whitespaces).hasSuffix(":") {
                currentTarget = String(line.trimmingCharacters(in: .whitespaces).dropLast())
                inDependencies = false
            } else if line == "    dependencies:" {
                inDependencies = true
            } else if inDependencies, line.hasPrefix("    "), !line.hasPrefix("      ") {
                inDependencies = false
            } else if inDependencies, let target = currentTarget {
                recordDependencyLine(line, for: target, into: &graph)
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
