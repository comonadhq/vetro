import Foundation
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

    @Test(
        "Catalog audit rejects missing language, empty string, self-build text, bad placeholders, and missing plurals"
    )
    func catalogAuditRejectsDefects() throws {
        let catalog = try JSONDecoder().decode(StringCatalogFile.self, from: Data(Self.defectiveCatalogJSON.utf8))
        let violations = StringCatalogAudit.audit(
            catalog: catalog,
            requiredLanguages: ["en-GB", "fr", "ja", "de"],
            expectedSourceLanguage: "en-GB",
            requiredKeys: ["NSCameraUsageDescription"]
        )

        #expect(violations.contains(.missingRequiredKey("NSCameraUsageDescription")))
        #expect(violations.contains(.missingLanguage(key: "App Title", language: "de")))
        #expect(violations.contains(.emptyValue(key: "App Title", language: "fr")))
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "App Title", language: "ja", token: "VETRO_DISABLE_BILLING")
            )
        )
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "External", language: "en-GB", token: "https://")
            )
        )
        #expect(
            violations.contains(
                .forbiddenSelfBuildOrWebLink(key: "External", language: "fr", token: "self-built")
            )
        )
        #expect(
            violations.contains(
                .missingPluralForm(key: "Connect to %@ (%lld routes)", language: "fr", form: "one")
            )
        )
        #expect(
            violations.contains(
                .placeholderMismatch(key: "Connect to %@ (%lld routes)", language: "ja")
            )
        )
    }

    private static let defectiveCatalogJSON = """
    {
      "sourceLanguage": "en-GB",
      "strings": {
        "Connect to %@ (%lld routes)": {
          "localizations": {
            "en-GB": {
              "stringUnit": { "state": "translated", "value": "Connect to %1$@ (%2$#@routes@)" },
              "substitutions": {
                "routes": {
                  "argNum": 2,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "one": { "stringUnit": { "state": "translated", "value": "%arg route" } },
                      "other": { "stringUnit": { "state": "translated", "value": "%arg routes" } }
                    }
                  }
                }
              }
            },
            "fr": {
              "stringUnit": { "state": "translated", "value": "Se connecter à %1$@ (%2$#@routes@)" },
              "substitutions": {
                "routes": {
                  "argNum": 2,
                  "formatSpecifier": "lld",
                  "variations": {
                    "plural": {
                      "other": { "stringUnit": { "state": "translated", "value": "%arg trajets" } }
                    }
                  }
                }
              }
            },
            "ja": {
              "stringUnit": { "state": "translated", "value": "%1$@ に接続" }
            }
          }
        },
        "App Title": {
          "localizations": {
            "en-GB": { "stringUnit": { "state": "translated", "value": "Vetro" } },
            "fr": { "stringUnit": { "state": "translated", "value": "   " } },
            "ja": { "stringUnit": { "state": "translated", "value": "Build with VETRO_DISABLE_BILLING" } }
          }
        },
        "External": {
          "localizations": {
            "en-GB": { "stringUnit": { "state": "translated", "value": "Visit https://example.com" } },
            "fr": { "stringUnit": { "state": "translated", "value": "Self-built app" } },
            "ja": { "stringUnit": { "state": "translated", "value": "Vetro" } }
          }
        }
      },
      "version": "1.0"
    }
    """

    @Test("British English fallback resolves development string for unsupported locale and translates French")
    func britishEnglishFallbackResolvesForUnsupportedLocale() {
        let english = String(
            localized: LocalizedStringResource("Disconnect", locale: Locale(identifier: "en-GB"), bundle: .main)
        )
        let french = String(
            localized: LocalizedStringResource("Disconnect", locale: Locale(identifier: "fr"), bundle: .main)
        )
        let fallback = String(
            localized: LocalizedStringResource("Disconnect", locale: Locale(identifier: "nl"), bundle: .main)
        )
        #expect(english == "Disconnect")
        #expect(french == "Déconnecter")
        #expect(fallback == english)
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

struct StringCatalogFile: Decodable, Sendable {
    let sourceLanguage: String
    let strings: [String: StringCatalogEntry]
    let version: String

    static func load(from url: URL) throws -> Self {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

struct StringCatalogEntry: Decodable, Sendable {
    let comment: String?
    let extractionState: String?
    let shouldTranslate: Bool?
    let localizations: [String: StringCatalogLocalization]?
}

struct StringCatalogLocalization: Decodable, Sendable {
    let stringUnit: StringCatalogUnit?
    let variations: StringCatalogVariations?
    let substitutions: [String: StringCatalogSubstitution]?
}

struct StringCatalogUnit: Decodable, Sendable {
    let state: String?
    let value: String
}

struct StringCatalogVariations: Decodable, Sendable {
    let plural: [String: StringCatalogLocalization]?
}

struct StringCatalogSubstitution: Decodable, Sendable {
    let argNum: Int?
    let formatSpecifier: String
    let variations: StringCatalogVariations?
}

enum StringCatalogViolation: Equatable, Sendable {
    case unexpectedSourceLanguage(expected: String, actual: String)
    case missingRequiredKey(String)
    case missingLanguage(key: String, language: String)
    case emptyValue(key: String, language: String)
    case missingPluralForm(key: String, language: String, form: String)
    case placeholderMismatch(key: String, language: String)
    case forbiddenSelfBuildOrWebLink(key: String, language: String, token: String)
}

enum StringCatalogAudit {
    static let forbiddenTokens: [String] = [
        "VETRO_DISABLE_BILLING",
        "self-build",
        "self-built",
        "self-building",
        "billing disabled",
        "comonadhq",
        "vetro.comonad",
        "comonad.co.uk",
        "homebrew",
        "sparkle",
        "github",
        "http://",
        "https://",
        "www."
    ]

    static func requiredPluralForms(for language: String) -> [String] {
        switch language {
        case "zh-Hans", "ja", "ko":
            ["other"]
        default:
            ["one", "other"]
        }
    }

    static func audit(
        catalog: StringCatalogFile,
        requiredLanguages: [String],
        expectedSourceLanguage: String,
        requiredKeys: [String] = []
    ) -> [StringCatalogViolation] {
        var violations: [StringCatalogViolation] = []
        if catalog.sourceLanguage != expectedSourceLanguage {
            violations.append(
                .unexpectedSourceLanguage(expected: expectedSourceLanguage, actual: catalog.sourceLanguage)
            )
        }
        for requiredKey in requiredKeys where catalog.strings[requiredKey] == nil {
            violations.append(.missingRequiredKey(requiredKey))
        }
        for key in catalog.strings.keys.sorted() {
            guard let entry = catalog.strings[key], entry.shouldTranslate != false else {
                continue
            }
            auditEntry(
                key: key,
                entry: entry,
                requiredLanguages: requiredLanguages,
                sourceLanguage: expectedSourceLanguage,
                violations: &violations
            )
        }
        return violations
    }

    private static func auditEntry(
        key: String,
        entry: StringCatalogEntry,
        requiredLanguages: [String],
        sourceLanguage: String,
        violations: inout [StringCatalogViolation]
    ) {
        let localizations = entry.localizations ?? [:]
        let expectedPlaceholders = localizations[sourceLanguage].map {
            effectivePlaceholders(in: $0, fallbackKey: key)
        } ?? extractPlaceholders(from: key)

        for language in requiredLanguages {
            guard let localization = localizations[language] else {
                violations.append(.missingLanguage(key: key, language: language))
                continue
            }
            auditLocalization(
                key: key,
                language: language,
                localization: localization,
                expectedPlaceholders: expectedPlaceholders,
                violations: &violations
            )
        }
    }

    private static func auditLocalization(
        key: String,
        language: String,
        localization: StringCatalogLocalization,
        expectedPlaceholders: [Int: String],
        violations: inout [StringCatalogViolation]
    ) {
        let leafValues = collectLeafValues(from: localization)
        if leafValues.isEmpty || leafValues
            .contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            violations.append(.emptyValue(key: key, language: language))
        }
        for text in leafValues {
            let lowered = text.lowercased()
            for token in forbiddenTokens where lowered.contains(token.lowercased()) {
                violations.append(.forbiddenSelfBuildOrWebLink(key: key, language: language, token: token))
            }
        }
        auditPluralForms(key: key, language: language, localization: localization, violations: &violations)
        let actualPlaceholders = effectivePlaceholders(in: localization, fallbackKey: nil)
        if actualPlaceholders != expectedPlaceholders {
            violations.append(.placeholderMismatch(key: key, language: language))
        }
    }

    private static func auditPluralForms(
        key: String,
        language: String,
        localization: StringCatalogLocalization,
        violations: inout [StringCatalogViolation]
    ) {
        let requiredForms = requiredPluralForms(for: language)
        if let plural = localization.variations?.plural {
            for form in requiredForms where plural[form]?.stringUnit?.value
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                violations.append(.missingPluralForm(key: key, language: language, form: form))
            }
        }
        if let substitutions = localization.substitutions {
            for name in substitutions.keys.sorted() {
                if let plural = substitutions[name]?.variations?.plural {
                    for form in requiredForms where plural[form]?.stringUnit?.value
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                        violations.append(.missingPluralForm(key: key, language: language, form: form))
                    }
                }
            }
        }
    }

    private static func collectLeafValues(from localization: StringCatalogLocalization) -> [String] {
        var values: [String] = []
        if let unit = localization.stringUnit {
            values.append(unit.value)
        }
        if let plural = localization.variations?.plural {
            for form in plural.keys.sorted() {
                if let nested = plural[form] {
                    values.append(contentsOf: collectLeafValues(from: nested))
                }
            }
        }
        if let substitutions = localization.substitutions {
            for name in substitutions.keys.sorted() {
                if let plural = substitutions[name]?.variations?.plural {
                    for form in plural.keys.sorted() {
                        if let nested = plural[form] {
                            values.append(contentsOf: collectLeafValues(from: nested))
                        }
                    }
                }
            }
        }
        return values
    }

    private static func effectivePlaceholders(
        in localization: StringCatalogLocalization,
        fallbackKey: String?
    ) -> [Int: String] {
        if let unit = localization.stringUnit {
            var map = extractPlaceholders(from: unit.value)
            if let substitutions = localization.substitutions {
                let subSpecs = extractSubstitutionRefs(from: unit.value)
                for (position, name) in subSpecs {
                    if let sub = substitutions[name] {
                        let resolvedPos = sub.argNum ?? position
                        map[resolvedPos] = sub.formatSpecifier
                    }
                }
            }
            return map
        }
        if let plural = localization.variations?.plural {
            let merged = plural.values.compactMap { $0.stringUnit?.value }.map(extractPlaceholders)
            if let first = merged.first, merged.allSatisfy({ $0 == first }) {
                return first
            }
            return [-1: "inconsistent-plural"]
        }
        return fallbackKey.map(extractPlaceholders) ?? [:]
    }

    private static func extractSubstitutionRefs(from text: String) -> [(Int, String)] {
        let pattern = #"%(\d+)\$#@([A-Za-z0-9_]+)@"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        var results: [(Int, String)] = []
        for match in regex.matches(in: text, range: range) {
            if let posRange = Range(match.range(at: 1), in: text),
               let nameRange = Range(match.range(at: 2), in: text),
               let pos = Int(text[posRange]) {
                results.append((pos, String(text[nameRange])))
            }
        }
        return results
    }

    static func extractPlaceholders(from text: String) -> [Int: String] {
        let sanitized = text.replacingOccurrences(of: "%%", with: "")
        let pattern = #"%(\d+\$)?(?:[+\-# 0]*\d*(?:\.\d+)?)?(hh|h|ll|l|q|L|z|t|j)?([@dDuUxXoOfeEgGcCsSpFaA])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return [:]
        }
        let range = NSRange(sanitized.startIndex ..< sanitized.endIndex, in: sanitized)
        var result: [Int: String] = [:]
        var nextImplicitPosition = 1
        for match in regex.matches(in: sanitized, range: range) {
            let position: Int
            if let posRange = Range(match.range(at: 1), in: sanitized) {
                let digits = sanitized[posRange].dropLast()
                position = Int(digits) ?? nextImplicitPosition
            } else {
                position = nextImplicitPosition
                nextImplicitPosition += 1
            }
            let lengthMod = Range(match.range(at: 2), in: sanitized).map { String(sanitized[$0]) } ?? ""
            let spec = Range(match.range(at: 3), in: sanitized).map { String(sanitized[$0]) } ?? ""
            result[position] = lengthMod + spec
        }
        return result
    }
}
