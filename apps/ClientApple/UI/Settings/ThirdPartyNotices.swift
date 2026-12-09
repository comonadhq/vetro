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
    let unlinkedSwiftPackages: [String]

    init(
        schemaVersion: Int,
        goVersion: String,
        entries: [ThirdPartyNoticeEntry],
        unlinkedGoModules: [String],
        unlinkedSwiftPackages: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.goVersion = goVersion
        self.entries = entries
        self.unlinkedGoModules = unlinkedGoModules
        self.unlinkedSwiftPackages = unlinkedSwiftPackages
    }

    static let empty = Self(
        schemaVersion: 1,
        goVersion: "",
        entries: [],
        unlinkedGoModules: [],
        unlinkedSwiftPackages: []
    )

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

struct ParsedGoMod: Equatable, Sendable {
    let goVersion: String?
    let modules: [String: String]
    let versionConflicts: [String: [String]]
}

struct SwiftPackageGraph: Equatable, Sendable {
    let directClientPackages: Set<String>
    let hostOnlyDirectPackages: Set<String>
    let resolvedPins: [String: String]
    let packageDependencies: [String: Set<String>]

    init(
        directClientPackages: Set<String>,
        hostOnlyDirectPackages: Set<String> = [],
        resolvedPins: [String: String],
        packageDependencies: [String: Set<String>] = [:]
    ) {
        self.directClientPackages = directClientPackages
        self.hostOnlyDirectPackages = hostOnlyDirectPackages
        self.resolvedPins = resolvedPins
        self.packageDependencies = packageDependencies
    }

    static let empty = Self(
        directClientPackages: [],
        hostOnlyDirectPackages: [],
        resolvedPins: [:],
        packageDependencies: [:]
    )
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
    case conflictingGoModuleVersions(module: String, versions: [String])
    case duplicateUnlinkedGoModule(String)
    case overlappingGoModule(String)
    case staleUnlinkedGoModule(String)
    case missingSwiftPackageNotice(String)
    case unresolvedSwiftPackage(String)
    case swiftPackageVersionMismatch(package: String, expected: String, actual: String)
    case staleSwiftPackageNotice(String)
    case conflictingSwiftPackagePins(package: String, versions: [String])
    case duplicateUnlinkedSwiftPackage(String)
    case overlappingSwiftPackage(String)
    case unverifiedUnlinkedSwiftPackage(String)
    case staleUnlinkedSwiftPackage(String)
    case forbiddenSelfBuildOrWebLink(entryID: String, token: String)
}

typealias ThirdPartyNoticeViolations = [ThirdPartyNoticeViolation]

enum ThirdPartyNoticeAudit {
    static let selfGoModulePath = "github.com/comonadhq/vetro/tailnet"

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

    static func audit(
        catalog: ThirdPartyNoticeCatalog,
        goModVersion: String,
        goModModules: [String: String],
        goModVersionConflicts: [String: [String]] = [:],
        swiftPackageGraph: SwiftPackageGraph
    ) -> ThirdPartyNoticeViolations {
        var violations: [ThirdPartyNoticeViolation] = []
        if catalog.schemaVersion != 1 {
            violations.append(.invalidSchemaVersion(catalog.schemaVersion))
        }
        if catalog.goVersion != goModVersion {
            violations.append(.goVersionMismatch(expected: goModVersion, actual: catalog.goVersion))
        }
        for module in goModVersionConflicts.keys.sorted() {
            let versions = goModVersionConflicts[module, default: []].sorted()
            violations.append(.conflictingGoModuleVersions(module: module, versions: versions))
        }

        let indexed = indexEntries(catalog.entries, goModVersion: goModVersion, violations: &violations)
        auditGoModules(
            indexedGoModules: indexed.goModules,
            unlinkedGoModules: catalog.unlinkedGoModules,
            goModModules: goModModules,
            violations: &violations
        )
        auditSwiftPackages(
            indexedSwiftPackages: indexed.swiftPackages,
            unlinkedSwiftPackages: catalog.unlinkedSwiftPackages,
            graph: swiftPackageGraph,
            violations: &violations
        )
        violations.append(contentsOf: auditAppStoreCopyCompliance(catalog: catalog))
        return violations
    }

    static func auditAppStoreCopyCompliance(catalog: ThirdPartyNoticeCatalog) -> ThirdPartyNoticeViolations {
        var violations: [ThirdPartyNoticeViolation] = []
        for entry in catalog.entries {
            let metadataFields = [
                entry.name,
                entry.version,
                entry.license,
                entry.notice,
                entry.sourceModule ?? ""
            ]
            for field in metadataFields {
                auditForbiddenTokens(in: field, entryID: entry.id, violations: &violations)
                for url in extractHTTPURLs(from: field) {
                    violations.append(.forbiddenSelfBuildOrWebLink(entryID: entry.id, token: url))
                }
            }
            auditForbiddenTokens(in: entry.licenseText, entryID: entry.id, violations: &violations)
            for url in extractHTTPURLs(from: entry.licenseText) where !allowedVerbatimApacheURLs.contains(url) {
                violations.append(.forbiddenSelfBuildOrWebLink(entryID: entry.id, token: url))
            }
        }
        return violations
    }

    private static func auditForbiddenTokens(
        in text: String,
        entryID: String,
        violations: inout [ThirdPartyNoticeViolation]
    ) {
        let lowered = text.lowercased()
        for token in forbiddenSelfBuildTokens where lowered.contains(token.lowercased()) {
            violations.append(.forbiddenSelfBuildOrWebLink(entryID: entryID, token: token))
        }
    }
}

private extension ThirdPartyNoticeAudit {
    struct IndexedEntries {
        var goModules: [String: ThirdPartyNoticeEntry] = [:]
        var swiftPackages: [String: ThirdPartyNoticeEntry] = [:]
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
                indexed.swiftPackages[key] = entry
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

    static func resolveClientSwiftReachability(
        directClientPackages: Set<String>,
        packageDependencies: [String: Set<String>]
    ) -> (reachable: Set<String>, closureComplete: Bool) {
        var reachable = directClientPackages
        var queue = Array(directClientPackages)
        var closureComplete = true
        while let current = queue.popLast() {
            guard let dependencies = packageDependencies[current] else {
                closureComplete = false
                continue
            }
            for dependency in dependencies where reachable.insert(dependency).inserted {
                queue.append(dependency)
            }
        }
        return (reachable, closureComplete)
    }

    static func normalizeSwiftPins(
        _ rawPins: [String: String],
        violations: inout [ThirdPartyNoticeViolation]
    ) -> (pins: [String: String], conflictingIDs: Set<String>) {
        var versionsByID: [String: Set<String>] = [:]
        for key in rawPins.keys.sorted() {
            if let version = rawPins[key] {
                versionsByID[key.lowercased(), default: []].insert(version)
            }
        }
        var normalized: [String: String] = [:]
        var conflictingIDs = Set<String>()
        for packageID in versionsByID.keys.sorted() {
            let versions = versionsByID[packageID, default: []].sorted()
            if versions.count > 1 {
                conflictingIDs.insert(packageID)
                violations.append(.conflictingSwiftPackagePins(package: packageID, versions: versions))
            } else if let version = versions.first {
                normalized[packageID] = version
            }
        }
        return (normalized, conflictingIDs)
    }

    static func normalizeSwiftDependencies(_ rawDependencies: [String: Set<String>]) -> [String: Set<String>] {
        var normalized: [String: Set<String>] = [:]
        for key in rawDependencies.keys.sorted() {
            let lowerKey = key.lowercased()
            let lowerValues = Set(rawDependencies[key, default: []].map { $0.lowercased() })
            normalized[lowerKey, default: []].formUnion(lowerValues)
        }
        return normalized
    }

    static func auditSwiftPackages(
        indexedSwiftPackages: [String: ThirdPartyNoticeEntry],
        unlinkedSwiftPackages: [String],
        graph: SwiftPackageGraph,
        violations: inout [ThirdPartyNoticeViolation]
    ) {
        var unlinkedSet = Set<String>()
        for packageID in unlinkedSwiftPackages {
            let normalized = packageID.lowercased()
            if !unlinkedSet.insert(normalized).inserted {
                violations.append(.duplicateUnlinkedSwiftPackage(normalized))
            }
        }
        let directNormalized = Set(graph.directClientPackages.map { $0.lowercased() })
        let hostOnlyNormalized = Set(graph.hostOnlyDirectPackages.map { $0.lowercased() })
        let (resolvedPins, conflictingPinIDs) = normalizeSwiftPins(graph.resolvedPins, violations: &violations)
        let dependencies = normalizeSwiftDependencies(graph.packageDependencies)
        let (clientReachable, closureComplete) = resolveClientSwiftReachability(
            directClientPackages: directNormalized,
            packageDependencies: dependencies
        )
        let allKnown = clientReachable.union(resolvedPins.keys).union(conflictingPinIDs)
        for packageID in allKnown.sorted() {
            let entry = indexedSwiftPackages[packageID]
            let isClientLinked = clientReachable.contains(packageID)
            let isUnlinked = unlinkedSet.contains(packageID)
            if isClientLinked, resolvedPins[packageID] == nil, !conflictingPinIDs.contains(packageID) {
                violations.append(.unresolvedSwiftPackage(packageID))
            }
            if isUnlinked, isClientLinked || entry != nil {
                violations.append(.overlappingSwiftPackage(packageID))
            } else if isUnlinked, !closureComplete || !hostOnlyNormalized.contains(packageID) {
                violations.append(.unverifiedUnlinkedSwiftPackage(packageID))
            } else if let entry {
                if let wantVersion = resolvedPins[packageID], entry.version != wantVersion {
                    violations.append(
                        .swiftPackageVersionMismatch(package: packageID, expected: wantVersion, actual: entry.version)
                    )
                }
            } else if !isUnlinked {
                violations.append(.missingSwiftPackageNotice(packageID))
            }
        }
        for packageID in indexedSwiftPackages.keys.sorted() where !allKnown.contains(packageID) {
            violations.append(.staleSwiftPackageNotice(packageID))
        }
        for packageID in unlinkedSet.sorted()
            where resolvedPins[packageID] == nil && !conflictingPinIDs.contains(packageID) {
            violations.append(.staleUnlinkedSwiftPackage(packageID))
        }
    }
}
