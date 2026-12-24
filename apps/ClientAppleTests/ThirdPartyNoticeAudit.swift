import Foundation
@testable import VetroClient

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
    case duplicateEntryID(String)
    case incompleteEntry(id: String)
    case missingGoRuntimeNotice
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
        swiftPackageGraph: SwiftPackageGraph
    ) -> ThirdPartyNoticeViolations {
        var violations: [ThirdPartyNoticeViolation] = []
        if catalog.schemaVersion != 1 {
            violations.append(.invalidSchemaVersion(catalog.schemaVersion))
        }

        let indexedSwiftPackages = indexSwiftPackages(catalog.entries, violations: &violations)
        auditSwiftPackages(
            indexedSwiftPackages: indexedSwiftPackages,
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
    static func indexSwiftPackages(
        _ entries: [ThirdPartyNoticeEntry],
        violations: inout [ThirdPartyNoticeViolation]
    ) -> [String: ThirdPartyNoticeEntry] {
        var seenIDs = Set<String>()
        var runtimeCount = 0
        var indexed: [String: ThirdPartyNoticeEntry] = [:]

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
            case .goModule:
                if entry.sourceModule?.isEmpty ?? true {
                    violations.append(.incompleteEntry(id: entry.id))
                }
            case .swiftPackage:
                let key = (entry.sourceModule ?? entry.id).lowercased()
                indexed[key] = entry
            }
        }
        if runtimeCount != 1 {
            violations.append(.missingGoRuntimeNotice)
        }
        return indexed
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
