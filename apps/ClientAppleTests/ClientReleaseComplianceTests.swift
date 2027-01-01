import Foundation
import Testing
@testable import VetroClient

@Suite("Client 1.0 Release Compliance")
struct ClientReleaseComplianceTests {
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
        "Notices cover SwiftPM dependencies with zero self-build links [control:client-third-party-notices]"
    )
    func bundledThirdPartyNoticesCoverSwiftPMGraph() throws {
        let catalog = try ThirdPartyNoticeCatalog.load(from: .main)
        let repoRoot = repositoryRootURL()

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

    @Test("The audit of the licenses finds each planted link [control:client-notice-audit]")
    func noticeAuditFindsEachPlantedLink() {
        let planted = ThirdPartyNoticeEntry(
            id: "planted",
            name: "Planted",
            version: "1.0",
            license: "Apache-2.0",
            category: .goModule,
            notice: "Build with VETRO_DISABLE_BILLING, see http://www.apache.org/licenses/",
            sourceModule: "HTTPS://example.com/self-build",
            licenseText: "http://www.apache.org/licenses/LICENSE-2.0 and HTTPS://EXAMPLE.COM/UPPER"
        )
        let catalog = ThirdPartyNoticeCatalog(
            schemaVersion: 1,
            goVersion: "",
            entries: [planted],
            unlinkedGoModules: []
        )
        let found = [
            "VETRO_DISABLE_BILLING",
            "http://www.apache.org/licenses/",
            "HTTPS://example.com/self-build",
            "HTTPS://EXAMPLE.COM/UPPER"
        ]
        #expect(ThirdPartyNoticeAudit.auditAppStoreCopyCompliance(catalog: catalog)
            == found.map { .forbiddenSelfBuildOrWebLink(entryID: "planted", token: $0) })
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
