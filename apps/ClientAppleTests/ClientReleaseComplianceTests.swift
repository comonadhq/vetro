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
        let clientSwiftPackages = ThirdPartyNoticeAudit.parseClientSwiftPackages(
            packageSwiftFiles: [rootPackageSwift, tailnetPackageSwift],
            projectYAML: projectYAML
        )
        #expect(clientSwiftPackages.isEmpty)

        let violations = ThirdPartyNoticeAudit.audit(
            catalog: catalog,
            goModVersion: goVersion,
            goModModules: parsedGoMod.modules,
            clientSwiftPackages: clientSwiftPackages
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

    @Test("Notice audit fails when go.mod or SwiftPM adds an unnoticed dependency")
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
                clientSwiftPackages: []
            ).isEmpty
        )

        var addedGoMod = goModModules
        addedGoMod["example.com/new-dep"] = "v1.0.0"
        let missingGo = ThirdPartyNoticeAudit.audit(
            catalog: baseCatalog,
            goModVersion: "1.27.4",
            goModModules: addedGoMod,
            clientSwiftPackages: []
        )
        #expect(missingGo.contains(.missingGoModuleNotice("example.com/new-dep")))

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
        let parsedPackages = ThirdPartyNoticeAudit.parseClientSwiftPackages(
            packageSwiftFiles: [manifest],
            projectYAML: syntheticYAML
        )
        #expect(parsedPackages == ["samplekit", "transitivekit", "corepkg"])
        let missingSwift = ThirdPartyNoticeAudit.audit(
            catalog: baseCatalog,
            goModVersion: "1.27.4",
            goModModules: goModModules,
            clientSwiftPackages: parsedPackages
        )
        #expect(missingSwift.contains(.missingSwiftPackageNotice("samplekit")))
        #expect(missingSwift.contains(.missingSwiftPackageNotice("transitivekit")))
        #expect(missingSwift.contains(.missingSwiftPackageNotice("corepkg")))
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

    private func sampleNoticeCatalog() -> ThirdPartyNoticeCatalog {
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

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
