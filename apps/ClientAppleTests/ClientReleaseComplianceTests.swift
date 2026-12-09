import Foundation
import Testing
@testable import VetroClient

@Suite("Client 1.0 Release Compliance")
struct ClientReleaseComplianceTests {
    @Test("VetroClient builds with CFBundleShortVersionString 1.0 [control:client-version-1-0]")
    func clientBundleVersionIsOnePointZero() throws {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(version == "1.0")

        let repoRoot = repositoryRootURL()
        let baseConfig = try String(
            contentsOf: repoRoot.appendingPathComponent("Config/Base.xcconfig"),
            encoding: .utf8
        )
        #expect(baseConfig.contains("MARKETING_VERSION = 0.2.0"))
    }

    @Test("PrivacyInfo.xcprivacy declares required-reason APIs and zero tracking [control:client-privacy-manifest]")
    func privacyManifestDeclaresRequiredReasonAPIsAndZeroTracking() throws {
        let manifestURL = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: manifestURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        let trackingDomains = try #require(plist["NSPrivacyTrackingDomains"] as? [String])
        #expect(trackingDomains.isEmpty)

        let collectedTypes = try #require(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        #expect(collectedTypes.count == 2)
        struct CollectedDataEntry: Equatable {
            let linked: Bool
            let tracking: Bool
            let purposes: Set<String>
        }
        var collectedByType: [String: CollectedDataEntry] = [:]
        for entry in collectedTypes {
            let typeName = try #require(entry["NSPrivacyCollectedDataType"] as? String)
            let linked = try #require(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool)
            let tracking = try #require(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool)
            let purposes = try #require(entry["NSPrivacyCollectedDataTypePurposes"] as? [String])
            #expect(collectedByType[typeName] == nil)
            collectedByType[typeName] = CollectedDataEntry(
                linked: linked,
                tracking: tracking,
                purposes: Set(purposes)
            )
        }
        let expectedCollected = CollectedDataEntry(
            linked: true,
            tracking: false,
            purposes: ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]
        )
        #expect(collectedByType == [
            "NSPrivacyCollectedDataTypeDeviceID": expectedCollected,
            "NSPrivacyCollectedDataTypeUserID": expectedCollected
        ])

        let apiTypes = try #require(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasonsByCategory: [String: Set<String>] = [:]
        for entry in apiTypes {
            let category = try #require(entry["NSPrivacyAccessedAPIType"] as? String)
            let reasons = try #require(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
            reasonsByCategory[category] = Set(reasons)
        }

        let expected: [String: Set<String>] = [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"],
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"]
        ]
        #expect(reasonsByCategory == expected)
    }

    @Test(
        "Notices cover Go and SwiftPM dependencies with zero self-build links [control:client-third-party-notices]"
    )
    func bundledThirdPartyNoticesCoverGoModAndSwiftPMGraph() throws {
        let catalog = try ThirdPartyNoticeCatalog.load(from: .main)
        let repoRoot = repositoryRootURL()

        let goModText = try String(
            contentsOf: repoRoot.appendingPathComponent("Packages/VetroTailnet/go/go.mod"),
            encoding: .utf8
        )
        let parsedGoMod = ThirdPartyNoticeAudit.parseGoMod(goModText)
        let goVersion = try #require(parsedGoMod.goVersion)
        #expect(!parsedGoMod.modules.isEmpty)

        let rootPackageSwift = try String(
            contentsOf: repoRoot.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let tailnetPackageSwift = try String(
            contentsOf: repoRoot.appendingPathComponent("Packages/VetroTailnet/Package.swift"),
            encoding: .utf8
        )
        let projectYAML = try String(
            contentsOf: repoRoot.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        let packageResolvedData = try Data(
            contentsOf: repoRoot.appendingPathComponent("Config/Package.resolved")
        )
        let swiftPackageGraph = ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [rootPackageSwift, tailnetPackageSwift],
            projectYAML: projectYAML,
            packageResolvedJSON: packageResolvedData
        )
        #expect(!swiftPackageGraph.resolvedPins.isEmpty)

        let violations = ThirdPartyNoticeAudit.audit(
            catalog: catalog,
            goModVersion: goVersion,
            goModModules: parsedGoMod.modules,
            swiftPackageGraph: swiftPackageGraph
        )
        #expect(violations.isEmpty)

        #expect(catalog.primaryEntries.map(\.id) == ["vetro", "noise-protocol"])
        let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(catalog.primaryEntries.first(where: { $0.id == "vetro" })?.version == bundleVersion)
        #expect(catalog.thirdPartyEntries.contains { $0.id == "go-runtime" })
        #expect(catalog.thirdPartyEntries.contains { $0.id == "tailscale.com" })
        #expect(catalog.thirdPartyEntries.contains { $0.id == "github.com/tailscale/wireguard-go" })
        #expect(catalog.filteredThirdPartyEntries(matching: "wireguard").map(\.id)
            == ["github.com/tailscale/wireguard-go"])

        let noticeViews = [
            "apps/ClientApple/UI/Settings/AboutSettingsView.swift",
            "apps/ClientApple/UI/Settings/ThirdPartyNoticesView.swift"
        ]
        for relativePath in noticeViews {
            let source = try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
            #expect(!source.contains("Link("))
            #expect(!source.contains("openURL"))
            #expect(source.contains("Text(verbatim:"))
        }
    }
}

extension ClientReleaseComplianceTests {
    @Test("Notice audit fails when go.mod or SwiftPM adds an unnoticed dependency or drifts in version")
    func noticeAuditRejectsMissingGoAndSwiftDependencies() {
        let baseCatalog = sampleNoticeCatalog()
        let goModModules = [
            "tailscale.com": "v1.106.3",
            "example.com/windows-only": "v0.1.0"
        ]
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
        let graph = sampleSwiftPackageGraph()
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

    @Test("Notice copy audit rejects self-build tokens and non-Apache URLs")
    func noticeAuditRejectsSelfBuildAndDisallowedURLs() {
        let leakyCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: [
                ThirdPartyNoticeEntry(
                    id: "bad-link",
                    name: "Bad",
                    version: "1.0",
                    license: "MIT",
                    category: .goModule,
                    notice: "Build with VETRO_DISABLE_BILLING",
                    sourceModule: "example.com/bad",
                    licenseText: "Visit https://example.com/self-build for downloads."
                )
            ],
            unlinkedGoModules: []
        )
        let copyViolations = ThirdPartyNoticeAudit.auditAppStoreCopyCompliance(catalog: leakyCatalog)
        let expectedBilling = ThirdPartyNoticeViolation.forbiddenSelfBuildOrWebLink(
            entryID: "bad-link",
            token: "VETRO_DISABLE_BILLING"
        )
        let expectedURL = ThirdPartyNoticeViolation.forbiddenSelfBuildOrWebLink(
            entryID: "bad-link",
            token: "https://example.com/self-build"
        )
        #expect(copyViolations.contains(expectedBilling))
        #expect(copyViolations.contains(expectedURL))
    }

    @Test("Notice copy audit inspects sourceModule, uppercase schemes, and restricts Apache URLs to licenseText")
    func noticeAuditInspectsSourceModuleAndUppercaseURLs() {
        let edgeCatalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "1.27.4",
            entries: [
                ThirdPartyNoticeEntry(
                    id: "edge-link",
                    name: "Edge",
                    version: "1.0",
                    license: "Apache-2.0",
                    category: .goModule,
                    notice: "http://www.apache.org/licenses/",
                    sourceModule: "HTTPS://example.com/module",
                    licenseText: "See HTTPS://EXAMPLE.COM/UPPER for details."
                )
            ],
            unlinkedGoModules: []
        )
        let edgeViolations = ThirdPartyNoticeAudit.auditAppStoreCopyCompliance(catalog: edgeCatalog)
        #expect(
            edgeViolations.contains(
                .forbiddenSelfBuildOrWebLink(entryID: "edge-link", token: "http://www.apache.org/licenses/")
            )
        )
        #expect(
            edgeViolations.contains(
                .forbiddenSelfBuildOrWebLink(entryID: "edge-link", token: "HTTPS://example.com/module")
            )
        )
        #expect(
            edgeViolations.contains(
                .forbiddenSelfBuildOrWebLink(entryID: "edge-link", token: "HTTPS://EXAMPLE.COM/UPPER")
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
        \texample.com/versioned v2.0.0
        )

        replace\texample.com/orig => example.com/fork v1.9.0
        replace (
        \texample.com/versioned v2.0.0 => example.com/versioned-fork v2.1.0
        )
        """
        let parsed = ThirdPartyNoticeAudit.parseGoMod(goMod)
        #expect(parsed.goVersion == "1.27.4")
        #expect(parsed.modules["example.com/tabmod"] == "v1.2.3")
        #expect(parsed.modules["example.com/fork"] == "v1.9.0")
        #expect(parsed.modules["example.com/orig"] == nil)
        #expect(parsed.modules["example.com/versioned-fork"] == "v2.1.0")
        #expect(parsed.modules["example.com/versioned"] == nil)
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

    func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
