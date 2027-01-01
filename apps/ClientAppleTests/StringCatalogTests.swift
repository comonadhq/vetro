import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client String Catalog Compliance")
struct StringCatalogTests {
    static let expectedLanguages = [
        "en-GB",
        "zh-Hans",
        "ja",
        "ko",
        "de",
        "fr",
        "es",
        "pt-BR",
        "it"
    ]

    @Test("Bundle declares en-GB development language and 9 CFBundleLocalizations [control:client-string-catalog]")
    func bundleDeclaresNineLanguagesAndCatalogsPassAudit() throws {
        let devRegion = Bundle.main.object(forInfoDictionaryKey: "CFBundleDevelopmentRegion") as? String
        #expect(devRegion == "en-GB")

        let bundleLocalizations = try #require(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String]
        )
        #expect(bundleLocalizations == Self.expectedLanguages)

        let repoRoot = repositoryRootURL()
        let localizableURL = repoRoot.appendingPathComponent("apps/ClientApple/Localizable.xcstrings")
        let infoPlistCatalogURL = repoRoot.appendingPathComponent("apps/ClientApple/InfoPlist.xcstrings")
        let infoPlistURL = repoRoot.appendingPathComponent("apps/ClientApple/Info.plist")

        let localizable = try StringCatalogFile.load(from: localizableURL)
        let infoPlistCatalog = try StringCatalogFile.load(from: infoPlistCatalogURL)
        #expect(!localizable.strings.isEmpty)

        let localizableViolations = StringCatalogAudit.audit(
            catalog: localizable,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB"
        )
        #expect(localizableViolations.isEmpty, "Localizable.xcstrings violations: \(localizableViolations)")

        let usageDescriptions = try loadUsageDescriptions(from: infoPlistURL)
        #expect(usageDescriptions.keys.contains("NSCameraUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSFaceIDUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSLocalNetworkUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSMicrophoneUsageDescription"))

        let infoPlistViolations = StringCatalogAudit.audit(
            catalog: infoPlistCatalog,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB",
            requiredKeys: Array(usageDescriptions.keys).sorted()
        )
        #expect(infoPlistViolations.isEmpty, "InfoPlist.xcstrings violations: \(infoPlistViolations)")

        for (key, plistValue) in usageDescriptions {
            let catalogValue = infoPlistCatalog.strings[key]?.localizations?["en-GB"]?.stringUnit?.value
            #expect(catalogValue == plistValue, "InfoPlist.xcstrings en-GB value for \(key) differs from Info.plist")
        }

        for language in bundleLocalizations {
            let lprojPath = Bundle.main.path(forResource: language, ofType: "lproj")
            #expect(lprojPath != nil, "Missing compiled \(language).lproj in VetroClient bundle")
        }
    }

    @Test("The audit finds a planted self-build text and a planted web link", arguments: [
        "Build with VETRO_DISABLE_BILLING",
        "Visit https://example.com",
        "Vous pouvez vous-même compiler l’application.",
        "vetro.рф/guide"
    ])
    func auditFindsPlantedLinks(text: String) throws {
        let unit = StringCatalogUnit(state: "translated", value: text)
        let localization = StringCatalogLocalization(stringUnit: unit, variations: nil, substitutions: nil)
        let entry = StringCatalogEntry(
            comment: nil,
            extractionState: nil,
            shouldTranslate: nil,
            localizations: ["fr": localization]
        )
        let violations = StringCatalogAudit.audit(
            catalog: StringCatalogFile(sourceLanguage: "fr", strings: ["Planted": entry], version: "1.0"),
            requiredLanguages: ["fr"],
            expectedSourceLanguage: "fr"
        )
        #expect(violations.contains {
            if case .forbiddenSelfBuildOrWebLink = $0 { true } else { false }
        })
        for pattern in StringCatalogAudit.forbiddenPatterns {
            _ = try NSRegularExpression(pattern: pattern)
        }
    }

    private func loadUsageDescriptions(from infoPlistURL: URL) throws -> [String: String] {
        let data = try Data(contentsOf: infoPlistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        var descriptions: [String: String] = [:]
        for (key, value) in plist where key.hasSuffix("UsageDescription") {
            if let text = value as? String {
                descriptions[key] = text
            }
        }
        return descriptions
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
