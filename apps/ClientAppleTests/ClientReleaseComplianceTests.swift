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

        #expect(matchesExpectedPrivacyManifest(plist))

        let widgetManifestURL = repositoryRootURL()
            .appendingPathComponent("apps/ClientApple/Widgets/PrivacyInfo.xcprivacy")
        let widgetData = try Data(contentsOf: widgetManifestURL)
        let widgetPlist = try #require(
            PropertyListSerialization.propertyList(from: widgetData, format: nil) as? [String: Any]
        )
        #expect(matchesExpectedWidgetPrivacyManifest(widgetPlist))

        if let plugInsURL = Bundle.main.builtInPlugInsURL {
            let widgetAppexURL = plugInsURL.appendingPathComponent("VetroWidgets.appex", isDirectory: true)
            let widgetBundle = try #require(Bundle(url: widgetAppexURL))
            let appBundleID = try #require(Bundle.main.bundleIdentifier)
            #expect(widgetBundle.bundleIdentifier == "\(appBundleID).widgets")
            let widgetVersion = widgetBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            #expect(widgetVersion == "1.0")
        }

        var withExtraKey = plist
        withExtraKey["NSUnexpectedKey"] = true
        #expect(!matchesExpectedPrivacyManifest(withExtraKey))

        var withDuplicateAPI = plist
        let apiTypes = try #require(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        withDuplicateAPI["NSPrivacyAccessedAPITypes"] = apiTypes + Array(apiTypes.prefix(1))
        #expect(!matchesExpectedPrivacyManifest(withDuplicateAPI))

        var withIntegerTracking = plist
        withIntegerTracking["NSPrivacyTracking"] = NSNumber(value: 0)
        #expect(!matchesExpectedPrivacyManifest(withIntegerTracking))

        var withIntegerLinked = plist
        var collected = try #require(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        collected[0]["NSPrivacyCollectedDataTypeLinked"] = NSNumber(value: 1)
        withIntegerLinked["NSPrivacyCollectedDataTypes"] = collected
        #expect(!matchesExpectedPrivacyManifest(withIntegerLinked))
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
        #expect(parsedGoMod.versionConflicts.isEmpty)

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
            goModVersionConflicts: parsedGoMod.versionConflicts,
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

    @Test("YAML project parser supports arbitrary indentation, plain apostrophes, and escaped keys")
    func projectYAMLParserSupportsArbitraryPositiveIndentation() {
        let threeSpaceYAML = """
        packages:
           ActualClient:
              url: https://github.com/example/ActualClient.git
           Phantom:
              url: https://github.com/example/Phantom.git
        targets:
           VetroClient:
              info:
                 properties:
                    CFBundleName: "Vetro
                       Client"
                    dependencies:
                       - package: Phantom
              dependencies:
              - package: ActualClient
        """
        let threeSpaceGraph = ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [],
            projectYAML: threeSpaceYAML,
            packageResolvedJSON: nil
        )
        #expect(threeSpaceGraph.directClientPackages == ["actualclient"])

        let quotedKeysYAML = """
        "packages":
          "QuotedClient":
            "url": "https://github.com/example/QuotedClient.git"
          O'Brien: # plain alias containing an apostrophe
            url: https://github.com/example/actual-id.git
          vendor-'tools: # plain alias with dash before apostrophe
            url: https://github.com/example/vendor-tools-id.git
        "targets":
          "VetroClient":
            "dependenc\\u0069es":
              - "package": "QuotedClient"
              - package: O'Brien
              - package: vendor-'tools # inline comment after plain value
        """
        let quotedGraph = ThirdPartyNoticeAudit.parseSwiftPackageGraph(
            packageSwiftFiles: [],
            projectYAML: quotedKeysYAML,
            packageResolvedJSON: nil
        )
        #expect(quotedGraph.directClientPackages == ["quotedclient", "actual-id", "vendor-tools-id"])
    }

    @Test("ClientAppBootstrap isolates test stores under DEBUG [control:client-debug-test-bootstrap]")
    @MainActor
    func clientAppBootstrapIsolatesTestStoresInDebug() {
        #expect(!ClientAppBootstrap.isRunningUnderTests(environment: [:]))
        #expect(!ClientAppBootstrap.isRunningUnderTests(environment: ["HOME": "/tmp"]))
        #expect(
            ClientAppBootstrap.isRunningUnderTests(
                environment: ["XCTestConfigurationFilePath": "/tmp/vetro.xctestconfiguration"]
            )
        )
        #expect(ClientAppBootstrap.isRunningUnderTests(environment: ["XCTestBundlePath": "/tmp/Vetro.xctest"]))
        #expect(ClientAppBootstrap.isRunningUnderTests(environment: ["XCTestSessionIdentifier": "session-1"]))

        let store = ClientAppBootstrap.makeInitialStore(
            environment: ["XCTestSessionIdentifier": "session-1"],
            arguments: []
        )
        #expect(store.clientTailnet == nil)
        #expect(store.networkPathMonitor == nil)
        #expect(store.entitlementSnapshot.mode == .selfBuilt)
    }
}

private extension ClientReleaseComplianceTests {
    func matchesExpectedPrivacyManifest(_ plist: [String: Any]) -> Bool {
        let expected: [String: Any] = [
            "NSPrivacyTracking": false,
            "NSPrivacyTrackingDomains": [String](),
            "NSPrivacyCollectedDataTypes": [
                [
                    "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeDeviceID",
                    "NSPrivacyCollectedDataTypeLinked": true,
                    "NSPrivacyCollectedDataTypeTracking": false,
                    "NSPrivacyCollectedDataTypePurposes": [
                        "NSPrivacyCollectedDataTypePurposeAppFunctionality"
                    ]
                ],
                [
                    "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeUserID",
                    "NSPrivacyCollectedDataTypeLinked": true,
                    "NSPrivacyCollectedDataTypeTracking": false,
                    "NSPrivacyCollectedDataTypePurposes": [
                        "NSPrivacyCollectedDataTypePurposeAppFunctionality"
                    ]
                ]
            ],
            "NSPrivacyAccessedAPITypes": [
                [
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                    "NSPrivacyAccessedAPITypeReasons": ["CA92.1", "1C8F.1"]
                ],
                [
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp",
                    "NSPrivacyAccessedAPITypeReasons": ["C617.1", "3B52.1"]
                ],
                [
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategorySystemBootTime",
                    "NSPrivacyAccessedAPITypeReasons": ["35F9.1"]
                ]
            ]
        ]
        return strictPlistEquals(plist, expected)
    }

    func matchesExpectedWidgetPrivacyManifest(_ plist: [String: Any]) -> Bool {
        let expected: [String: Any] = [
            "NSPrivacyTracking": false,
            "NSPrivacyTrackingDomains": [String](),
            "NSPrivacyCollectedDataTypes": [[String: Any]](),
            "NSPrivacyAccessedAPITypes": [
                [
                    "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                    "NSPrivacyAccessedAPITypeReasons": ["1C8F.1"]
                ]
            ]
        ]
        return strictPlistEquals(plist, expected)
    }

    func plistBoolean(_ value: Any) -> Bool? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        return nil
    }

    func strictPlistEquals(_ lhs: Any, _ rhs: Any) -> Bool {
        let leftBool = plistBoolean(lhs)
        let rightBool = plistBoolean(rhs)
        if leftBool != nil || rightBool != nil {
            return leftBool == rightBool
        }
        if let leftDict = lhs as? [String: Any], let rightDict = rhs as? [String: Any] {
            guard leftDict.count == rightDict.count else {
                return false
            }
            return leftDict.allSatisfy { key, value in
                guard let other = rightDict[key] else {
                    return false
                }
                return strictPlistEquals(value, other)
            }
        }
        if let leftArray = lhs as? [Any], let rightArray = rhs as? [Any] {
            guard leftArray.count == rightArray.count else {
                return false
            }
            return zip(leftArray, rightArray).allSatisfy { strictPlistEquals($0, $1) }
        }
        if let leftString = lhs as? String, let rightString = rhs as? String {
            return leftString == rightString
        }
        if let leftNumber = lhs as? NSNumber, let rightNumber = rhs as? NSNumber {
            return leftNumber == rightNumber
        }
        return false
    }

    func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
