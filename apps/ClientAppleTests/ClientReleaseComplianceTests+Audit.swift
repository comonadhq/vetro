import Foundation
import Testing
@testable import VetroClient

extension ClientReleaseComplianceTests {
    @Test("Notice audit fails when go.mod or SwiftPM adds an unnoticed dependency or drifts in version")
    func noticeAuditRejectsMissingGoAndSwiftDependencies() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = sampleGoModModules()
        #expect(
            ThirdPartyNoticeAudit.audit(
                catalog: baseCatalog,
                goModVersion: "1.27.4",
                goModModules: goModModules,
                swiftPackageGraph: .empty
            ).isEmpty
        )

        var addedGoMod = goModModules
        addedGoMod["example.com/new-dep"] = "v1.0.0"
        let missingGo = ThirdPartyNoticeAudit.audit(
            catalog: baseCatalog,
            goModVersion: "1.27.4",
            goModModules: addedGoMod,
            swiftPackageGraph: .empty
        )
        #expect(missingGo.contains(.missingGoModuleNotice("example.com/new-dep")))

        let graph = sampleSwiftPackageGraph()
        #expect(graph.directClientPackages == ["samplekit", "transitivekit", "corepkg"])
        #expect(graph.hostOnlyDirectPackages == ["sparkle"])
        #expect(graph.resolvedPins["transitivepin"] == "deadbeef")
        let missingSwift = ThirdPartyNoticeAudit.audit(
            catalog: baseCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: graph
        )
        #expect(missingSwift.contains(.missingSwiftPackageNotice("samplekit")))
        #expect(missingSwift.contains(.missingSwiftPackageNotice("transitivekit")))
        #expect(missingSwift.contains(.missingSwiftPackageNotice("corepkg")))
        #expect(missingSwift.contains(.missingSwiftPackageNotice("transitivepin")))
    }

    @Test("Notice audit passes matching SwiftPM graphs and rejects overlapping unlinked pins")
    func noticeAuditValidatesMatchingSwiftPackageGraphAndOverlap() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = sampleGoModModules()
        let graph = sampleClosedSwiftPackageGraph()
        let matchingEntries = [
            sampleSwiftEntry(id: "samplekit", version: "1.2.3"),
            sampleSwiftEntry(id: "transitivekit", version: "2.0.0"),
            sampleSwiftEntry(id: "corepkg", version: "3.1.0"),
            sampleSwiftEntry(id: "transitivepin", version: "deadbeef")
        ]
        let matchingCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + matchingEntries,
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle"]
        )
        #expect(
            ThirdPartyNoticeAudit.audit(
                catalog: matchingCatalog,
                goModVersion: "1.27.4",
                goModModules: goModModules,
                swiftPackageGraph: graph
            ).isEmpty
        )

        let overlapCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + matchingEntries,
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle", "samplekit"]
        )
        let overlapViolations = ThirdPartyNoticeAudit.audit(
            catalog: overlapCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: graph
        )
        #expect(overlapViolations.contains(.overlappingSwiftPackage("samplekit")))
    }

    @Test("Notice audit rejects unpinned direct Client packages and unverified unlinked transitive pins")
    func noticeAuditRejectsUnpinnedDirectPackagesAndUnverifiedTransitivePins() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = sampleGoModModules()
        let graph = sampleSwiftPackageGraph()

        let unpinnedGraph = SwiftPackageGraph(
            directClientPackages: ["unpinnedkit"],
            hostOnlyDirectPackages: ["sparkle"],
            resolvedPins: ["sparkle": "2.10.1"]
        )
        let unpinnedCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + [sampleSwiftEntry(id: "unpinnedkit", version: "9.9.9")],
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle"]
        )
        let unpinnedViolations = ThirdPartyNoticeAudit.audit(
            catalog: unpinnedCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: unpinnedGraph
        )
        #expect(unpinnedViolations.contains(.unresolvedSwiftPackage("unpinnedkit")))

        let unverifiedUnlinkedCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + [
                sampleSwiftEntry(id: "samplekit", version: "1.2.3"),
                sampleSwiftEntry(id: "transitivekit", version: "2.0.0"),
                sampleSwiftEntry(id: "corepkg", version: "3.1.0")
            ],
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle", "transitivepin"]
        )
        let unverifiedViolations = ThirdPartyNoticeAudit.audit(
            catalog: unverifiedUnlinkedCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: graph
        )
        #expect(unverifiedViolations.contains(.unverifiedUnlinkedSwiftPackage("transitivepin")))
    }

    @Test("Notice audit rejects Host-declared packages that Client could reach transitively")
    func noticeAuditRejectsHostPackageReachableTransitivelyFromClient() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = sampleGoModModules()
        let sharedDependencyYAML = """
        packages:
        # Shared Host package
          Shared:
            url: https://github.com/example/Shared.git
        # Client package
          ClientKit:
            url: https://github.com/example/ClientKit.git
        targets:
          VetroHost:
            dependencies:
              - package: Shared
        # Column-zero comment before VetroClient
          VetroClient:
            dependencies:
              - package: ClientKit
        """
        let sharedResolved = Data("""
        {
          "pins": [
            { "identity": "shared", "state": { "version": "2.0.0" } },
            { "identity": "clientkit", "state": { "version": "1.0.0" } }
          ]
        }
        """.utf8)
        let sharedGraph = ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [],
            projectYAML: sharedDependencyYAML,
            packageResolvedJSON: sharedResolved
        )
        let sharedCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + [sampleSwiftEntry(id: "clientkit", version: "1.0.0")],
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["shared"]
        )
        let sharedViolations = ThirdPartyNoticeAudit.audit(
            catalog: sharedCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: sharedGraph
        )
        #expect(sharedViolations.contains(.unverifiedUnlinkedSwiftPackage("shared")))

        let transitiveSharedGraph = SwiftPackageGraph(
            directClientPackages: sharedGraph.directClientPackages,
            hostOnlyDirectPackages: sharedGraph.hostOnlyDirectPackages,
            resolvedPins: sharedGraph.resolvedPins,
            packageDependencies: ["clientkit": ["shared"], "shared": []]
        )
        let transitiveOverlap = ThirdPartyNoticeAudit.audit(
            catalog: sharedCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: transitiveSharedGraph
        )
        #expect(transitiveOverlap.contains(.overlappingSwiftPackage("shared")))
    }

    @Test("YAML project parser supports arbitrary positive indentation and same-indent sequence items")
    func projectYAMLParserSupportsArbitraryPositiveIndentation() {
        let threeSpaceYAML = """
        packages:
           ActualClient:
              url: https://github.com/example/ActualClient.git
        targets:
           VetroClient:
              dependencies:
              - package: ActualClient
        """
        let threeSpaceGraph = ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [],
            projectYAML: threeSpaceYAML,
            packageResolvedJSON: nil
        )
        #expect(threeSpaceGraph.directClientPackages == ["actualclient"])
    }

    @Test("Notice audit normalizes mixed-case SwiftPM graph keys without trapping")
    func noticeAuditNormalizesMixedCaseSwiftPackageGraphKeysWithoutTrapping() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = sampleGoModModules()
        let matchingMixedCaseGraph = SwiftPackageGraph(
            directClientPackages: ["ClientKit"],
            hostOnlyDirectPackages: ["Sparkle"],
            resolvedPins: ["ClientKit": "1.0.0", "clientkit": "1.0.0", "Sparkle": "2.10.1"],
            packageDependencies: ["ClientKit": [], "clientkit": []]
        )
        let matchingCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + [sampleSwiftEntry(id: "clientkit", version: "1.0.0")],
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle"]
        )
        #expect(
            ThirdPartyNoticeAudit.audit(
                catalog: matchingCatalog,
                goModVersion: "1.27.4",
                goModModules: goModModules,
                swiftPackageGraph: matchingMixedCaseGraph
            ).isEmpty
        )

        let conflictingMixedCaseGraph = SwiftPackageGraph(
            directClientPackages: ["ClientKit"],
            hostOnlyDirectPackages: ["Sparkle"],
            resolvedPins: ["ClientKit": "1.0.0", "clientkit": "2.0.0", "Sparkle": "2.10.1"],
            packageDependencies: ["ClientKit": ["DepA"], "clientkit": ["DepB"], "depa": [], "depb": []]
        )
        let conflictViolations = ThirdPartyNoticeAudit.audit(
            catalog: matchingCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            swiftPackageGraph: conflictingMixedCaseGraph
        )
        #expect(
            conflictViolations.contains(
                .conflictingSwiftPackagePins(package: "clientkit", versions: ["1.0.0", "2.0.0"])
            )
        )
    }

    @Test("Notice audit rejects SwiftPM version and revision drift against Package.resolved")
    func noticeAuditRejectsSwiftPackageVersionAndRevisionDrift() {
        let baseCatalog = sampleNoticeCatalog()
        let versionDriftCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: baseCatalog.entries + [
                sampleSwiftEntry(id: "samplekit", version: "0.9.0"),
                sampleSwiftEntry(id: "transitivekit", version: "2.0.0"),
                sampleSwiftEntry(id: "corepkg", version: "3.1.0"),
                sampleSwiftEntry(id: "transitivepin", version: "00000000")
            ],
            unlinkedGoModules: baseCatalog.unlinkedGoModules,
            unlinkedSwiftPackages: ["sparkle"]
        )
        let versionViolations = ThirdPartyNoticeAudit.audit(
            catalog: versionDriftCatalog,
            goModVersion: "1.27.4",
            goModModules: sampleGoModModules(),
            swiftPackageGraph: sampleSwiftPackageGraph()
        )
        #expect(
            versionViolations.contains(
                .swiftPackageVersionMismatch(package: "samplekit", expected: "1.2.3", actual: "0.9.0")
            )
        )
        #expect(
            versionViolations.contains(
                .swiftPackageVersionMismatch(package: "transitivepin", expected: "deadbeef", actual: "00000000")
            )
        )
    }

    @Test("go.mod parser handles tab-separated directives and effective replace metadata")
    func goModParserHandlesTabRequireAndReplaceDirectives() {
        let goMod = """
        module github.com/comonadhq/vetro/tailnet

        go\t1.27.4

        require\texample.com/tabmod v1.2.3
        require\texample.com/orig v1.0.0
        require (
        \texample.com/versioned v1.4.0
        \texample.com/precedence v1.2.0
        \texample.com/dup v1.0.0
        \texample.com/dup v1.1.0
        )

        replace\texample.com/orig => example.com/fork v1.9.0
        replace (
        \texample.com/versioned v1.4.0 => example.com/versioned-fork v1.5.0
        \texample.com/precedence => example.com/wild v1.0.0
        \texample.com/precedence v1.2.0 => example.com/exact v1.3.0
        \texample.com/dup v1.0.0 => example.com/other v1.9.0
        )
        """
        let parsed = ThirdPartyNoticeAudit.parseGoMod(goMod)
        #expect(parsed.goVersion == "1.27.4")
        #expect(parsed.modules["example.com/tabmod"] == "v1.2.3")
        #expect(parsed.modules["example.com/fork"] == "v1.9.0")
        #expect(parsed.modules["example.com/orig"] == nil)
        #expect(parsed.modules["example.com/versioned-fork"] == "v1.5.0")
        #expect(parsed.modules["example.com/versioned"] == nil)
        #expect(parsed.modules["example.com/exact"] == "v1.3.0")
        #expect(parsed.modules["example.com/wild"] == nil)
        #expect(parsed.modules["example.com/precedence"] == nil)
        #expect(parsed.modules["example.com/other"] == "v1.9.0")
        #expect(parsed.modules["example.com/dup"] == "v1.1.0")
        #expect(parsed.versionConflicts.isEmpty)
    }

    @Test("go.mod parser and audit reject conflicting effective replacement versions")
    func goModParserAndAuditRejectConflictingEffectiveReplacementVersions() {
        let goMod = """
        module github.com/comonadhq/vetro/tailnet

        go 1.27.4

        require (
        \texample.com/a v1.0.0
        \texample.com/b v1.0.0
        \texample.com/c v1.0.0
        \texample.com/direct v1.5.0
        \texample.com/d v1.0.0
        \texample.com/e v1.0.0
        )

        replace (
        \texample.com/a => "example.com/\\x66ork" v1.1.0
        \texample.com/b => example.com/fork v1.2.0
        \texample.com/c => `example.com/direct` v1.4.0
        \texample.com/d => "example.com/\\u0073\\141\\U0000006de" v1.0.0
        \texample.com/e => example.com/same v1.0.0
        )
        """
        let parsed = ThirdPartyNoticeAudit.parseGoMod(goMod)
        #expect(parsed.modules["example.com/same"] == "v1.0.0")
        #expect(parsed.modules["example.com/fork"] == nil)
        #expect(parsed.modules["example.com/direct"] == nil)
        #expect(parsed.versionConflicts["example.com/fork"] == ["v1.1.0", "v1.2.0"])
        #expect(parsed.versionConflicts["example.com/direct"] == ["v1.4.0", "v1.5.0"])

        let violations = ThirdPartyNoticeAudit.audit(
            catalog: sampleNoticeCatalog(),
            goModVersion: "1.27.4",
            goModModules: parsed.modules,
            goModVersionConflicts: parsed.versionConflicts,
            swiftPackageGraph: .empty
        )
        #expect(
            violations.contains(
                .conflictingGoModuleVersions(module: "example.com/fork", versions: ["v1.1.0", "v1.2.0"])
            )
        )
        #expect(
            violations.contains(
                .conflictingGoModuleVersions(module: "example.com/direct", versions: ["v1.4.0", "v1.5.0"])
            )
        )
    }
}

private extension ClientReleaseComplianceTests {
    func sampleGoModModules() -> [String: String] {
        [
            "tailscale.com": "v1.106.3",
            "example.com/windows-only": "v0.1.0"
        ]
    }

    func sampleNoticeCatalog() -> ThirdPartyNoticeCatalog {
        ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: [
                ThirdPartyNoticeEntry(
                    id: "go-runtime",
                    name: "Go Standard Library & Runtime",
                    version: "1.27.4",
                    license: "BSD-3-Clause",
                    category: .goRuntime,
                    notice: "Go runtime",
                    sourceModule: "std",
                    licenseText: "Copyright 2009 The Go Authors."
                ),
                ThirdPartyNoticeEntry(
                    id: "tailscale.com",
                    name: "Tailscale",
                    version: "v1.106.3",
                    license: "BSD-3-Clause",
                    category: .goModule,
                    notice: "tailscale.com",
                    sourceModule: "tailscale.com",
                    licenseText: "Copyright (c) 2020 Tailscale Inc & contributors."
                )
            ],
            unlinkedGoModules: ["example.com/windows-only"]
        )
    }

    func sampleSwiftPackageGraph() -> SwiftPackageGraph {
        let syntheticYAML = """
        packages:
          Sparkle:
            url: https://github.com/sparkle-project/Sparkle
          SampleKit:
            url: https://github.com/example/SampleKit.git
          TransitiveKit:
            url: https://github.com/example/TransitiveKit.git
        targets:
          NetworkAdapters:
            dependencies:
              - package: TransitiveKit
          VetroHost:
            dependencies:
              - package: Sparkle
          VetroClient:
            dependencies:
              - target: NetworkAdapters_iOS
              - package: SampleKit
        """
        let manifest = #"dependencies: [.package(url: "https://github.com/example/CorePkg.git", from: "1.0.0")]"#
        let resolvedJSON = Data("""
        {
          "pins": [
            { "identity": "sparkle", "state": { "version": "2.10.1" } },
            { "identity": "samplekit", "state": { "version": "1.2.3" } },
            { "identity": "transitivekit", "state": { "version": "2.0.0" } },
            { "identity": "corepkg", "state": { "version": "3.1.0" } },
            { "identity": "transitivepin", "state": { "revision": "deadbeef" } }
          ]
        }
        """.utf8)
        return ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [manifest],
            projectYAML: syntheticYAML,
            packageResolvedJSON: resolvedJSON
        )
    }

    func sampleClosedSwiftPackageGraph() -> SwiftPackageGraph {
        let base = sampleSwiftPackageGraph()
        return SwiftPackageGraph(
            directClientPackages: base.directClientPackages,
            hostOnlyDirectPackages: base.hostOnlyDirectPackages,
            resolvedPins: base.resolvedPins,
            packageDependencies: [
                "samplekit": ["transitivepin"],
                "transitivekit": [],
                "corepkg": [],
                "transitivepin": []
            ]
        )
    }

    func sampleSwiftEntry(id: String, version: String) -> ThirdPartyNoticeEntry {
        ThirdPartyNoticeEntry(
            id: id,
            name: id,
            version: version,
            license: "MIT",
            category: .swiftPackage,
            notice: id,
            sourceModule: id,
            licenseText: "MIT License"
        )
    }
}
