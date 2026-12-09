import Foundation

enum ThirdPartyNoticeCategory: String, Codable, CaseIterable, Equatable, Sendable {
    case app
    case specification
    case goRuntime
    case goModule
    case swiftPackage
}

struct ThirdPartyNoticeEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let version: String
    let license: String
    let category: ThirdPartyNoticeCategory
    let notice: String
    let sourceModule: String?
    let licenseText: String
}

enum ThirdPartyNoticeLoadError: Error, Equatable, Sendable {
    case resourceMissing
    case unreadableData
    case invalidJSON
}

struct ThirdPartyNoticeCatalog: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let goVersion: String
    let entries: [ThirdPartyNoticeEntry]
    let unlinkedGoModules: [String]

    static let empty = Self(schemaVersion: 1, goVersion: "", entries: [], unlinkedGoModules: [])

    static func load(from bundle: Bundle = .main) throws(ThirdPartyNoticeLoadError) -> Self {
        guard let url = bundle.url(forResource: "ThirdPartyNotices", withExtension: "json") else {
            throw .resourceMissing
        }
        guard let data = try? Data(contentsOf: url) else {
            throw .unreadableData
        }
        guard let decoded = try? JSONDecoder().decode(Self.self, from: data) else {
            throw .invalidJSON
        }
        return decoded
    }

    var primaryEntries: [ThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: true
            case .goRuntime, .goModule, .swiftPackage: false
            }
        }
    }

    var thirdPartyEntries: [ThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: false
            case .goRuntime, .goModule, .swiftPackage: true
            }
        }
    }

    func filteredThirdPartyEntries(matching query: String) -> [ThirdPartyNoticeEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return thirdPartyEntries
        }
        return thirdPartyEntries.filter { entry in
            let fields = [entry.name, entry.version, entry.license, entry.notice]
                + (entry.sourceModule.map { [$0] } ?? [])
            return fields.contains { $0.localizedStandardContains(needle) }
        }
    }
}

enum ThirdPartyNoticeViolation: Equatable, Sendable {
    case invalidSchemaVersion(Int)
    case goVersionMismatch(expected: String, actual: String)
    case duplicateEntryID(String)
    case incompleteEntry(id: String)
    case missingGoRuntimeNotice
    case goRuntimeVersionMismatch(expected: String, actual: String)
    case missingGoModuleNotice(String)
    case goModuleVersionMismatch(module: String, expected: String, actual: String)
    case staleGoModuleNotice(String)
    case duplicateUnlinkedGoModule(String)
    case overlappingGoModule(String)
    case staleUnlinkedGoModule(String)
    case missingSwiftPackageNotice(String)
    case forbiddenSelfBuildOrWebLink(entryID: String, token: String)
}

enum ThirdPartyNoticeAudit {
    private static let selfGoModulePath = "github.com/comonadhq/vetro/tailnet"

    private static let allowedVerbatimApacheURLs: Set<String> = [
        "http://www.apache.org/licenses/",
        "http://www.apache.org/licenses/LICENSE-2.0"
    ]

    private static let forbiddenSelfBuildTokens: [String] = [
        "VETRO_DISABLE_BILLING",
        "self-building",
        "comonadhq",
        "vetro.comonad",
        "comonad.co.uk",
        "homebrew",
        "sparkle-project"
    ]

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

    static func parseClientSwiftPackages(
        packageSwiftFiles: [String],
        projectYAML: String
    ) -> Set<String> {
        var packages = Set<String>()
        for manifest in packageSwiftFiles {
            packages.formUnion(extractRemoteSwiftPackageURLs(from: manifest))
        }
        let projectPackages = extractProjectYAMLPackages(from: projectYAML)
        let clientPackages = extractTransitiveTargetPackages(from: projectYAML, rootTarget: "VetroClient")
        for packageName in clientPackages {
            let identity = projectPackages[packageName] ?? packageName.lowercased()
            packages.insert(identity)
        }
        return packages
    }

    static func audit(
        catalog: ThirdPartyNoticeCatalog,
        goModVersion: String,
        goModModules: [String: String],
        clientSwiftPackages: Set<String>
    ) -> [ThirdPartyNoticeViolation] {
        var violations: [ThirdPartyNoticeViolation] = []
        if catalog.schemaVersion != 1 {
            violations.append(.invalidSchemaVersion(catalog.schemaVersion))
        }
        if catalog.goVersion != goModVersion {
            violations.append(.goVersionMismatch(expected: goModVersion, actual: catalog.goVersion))
        }

        let indexed = indexEntries(catalog.entries, goModVersion: goModVersion, violations: &violations)
        auditGoModules(
            indexedGoModules: indexed.goModules,
            unlinkedGoModules: catalog.unlinkedGoModules,
            goModModules: goModModules,
            violations: &violations
        )
        for packageID in clientSwiftPackages.sorted() where !indexed.swiftPackages.contains(packageID.lowercased()) {
            violations.append(.missingSwiftPackageNotice(packageID))
        }
        violations.append(contentsOf: auditAppStoreCopyCompliance(catalog: catalog))
        return violations
    }

    static func auditAppStoreCopyCompliance(catalog: ThirdPartyNoticeCatalog) -> [ThirdPartyNoticeViolation] {
        var violations: [ThirdPartyNoticeViolation] = []
        for entry in catalog.entries {
            let fields = [entry.name, entry.version, entry.license, entry.notice, entry.licenseText]
            for field in fields {
                let lowered = field.lowercased()
                for token in forbiddenSelfBuildTokens where lowered.contains(token.lowercased()) {
                    violations.append(.forbiddenSelfBuildOrWebLink(entryID: entry.id, token: token))
                }
                for url in extractHTTPURLs(from: field) where !allowedVerbatimApacheURLs.contains(url) {
                    violations.append(.forbiddenSelfBuildOrWebLink(entryID: entry.id, token: url))
                }
            }
        }
        return violations
    }
}

private extension ThirdPartyNoticeAudit {
    struct IndexedEntries {
        var goModules: [String: ThirdPartyNoticeEntry] = [:]
        var swiftPackages: Set<String> = []
    }

    static func indexEntries(
        _ entries: [ThirdPartyNoticeEntry],
        goModVersion: String,
        violations: inout [ThirdPartyNoticeViolation]
    ) -> IndexedEntries {
        var seenIDs = Set<String>()
        var runtimeCount = 0
        var indexed = IndexedEntries()

        for entry in entries {
            if !seenIDs.insert(entry.id).inserted {
                violations.append(.duplicateEntryID(entry.id))
            }
            if entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || entry.license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || entry.licenseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                violations.append(.incompleteEntry(id: entry.id))
            }
            switch entry.category {
            case .app, .specification:
                break
            case .goRuntime:
                runtimeCount += 1
                if entry.version != goModVersion {
                    violations.append(.goRuntimeVersionMismatch(expected: goModVersion, actual: entry.version))
                }
            case .goModule:
                if let module = entry.sourceModule, !module.isEmpty {
                    indexed.goModules[module] = entry
                } else {
                    violations.append(.incompleteEntry(id: entry.id))
                }
            case .swiftPackage:
                let key = (entry.sourceModule ?? entry.id).lowercased()
                indexed.swiftPackages.insert(key)
            }
        }
        if runtimeCount != 1 {
            violations.append(.missingGoRuntimeNotice)
        }
        return indexed
    }

    static func auditGoModules(
        indexedGoModules: [String: ThirdPartyNoticeEntry],
        unlinkedGoModules: [String],
        goModModules: [String: String],
        violations: inout [ThirdPartyNoticeViolation]
    ) {
        var unlinkedSet = Set<String>()
        for module in unlinkedGoModules where !unlinkedSet.insert(module).inserted {
            violations.append(.duplicateUnlinkedGoModule(module))
        }
        for module in goModModules.keys.sorted() {
            let entry = indexedGoModules[module]
            let isUnlinked = unlinkedSet.contains(module)
            if entry != nil, isUnlinked {
                violations.append(.overlappingGoModule(module))
            } else if let entry {
                let wantVersion = goModModules[module] ?? ""
                if entry.version != wantVersion {
                    violations.append(
                        .goModuleVersionMismatch(module: module, expected: wantVersion, actual: entry.version)
                    )
                }
            } else if !isUnlinked {
                violations.append(.missingGoModuleNotice(module))
            }
        }
        for module in indexedGoModules.keys.sorted() where goModModules[module] == nil {
            violations.append(.staleGoModuleNotice(module))
        }
        for module in unlinkedSet.sorted() where goModModules[module] == nil {
            violations.append(.staleUnlinkedGoModule(module))
        }
    }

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

    struct TargetDependencies {
        var targets: Set<String> = []
        var packages: Set<String> = []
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
