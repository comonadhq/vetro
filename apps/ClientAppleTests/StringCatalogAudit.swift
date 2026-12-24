import Foundation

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

    static let forbiddenPatterns: [String] = [
        #"(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]{0,61}[\p{L}\p{N}])?\.)+"#
            + #"\p{L}{2,15}(?:/[^\s。，、；：！？]*)?"#,
        #"auto-?compil\w*|\bcompil\w*|\bkompilier\w*|selbst\s*(?:bauen|gebaut\w*)"#,
        #"\b(?:construi\w*|build\w*|bauen)\b.{0,32}\b"#
            + #"(?:l['’]app\w*|application|vetro|source|sources|quellcode|código|sorgente|gratuit\w*|kostenlos|gratis"#
            + #"|débloquer|freischalt\w*|desbloquear|sbloccare|vous-?même|selbst|yourself)\b"#,
        #"(?:depuis\s+les\s+sources|aus\s+dem\s+quellcode|desde\s+el\s+código\s+fuente"#
            + #"|dal\s+codice\s+sorgente|do\s+código-?fonte)"#,
        #"(?:facturation\s+désactivée|sans\s+facturation|abrechnung\s+deaktiviert|ohne\s+abrechnung"#
            + #"|facturación\s+desactivada|sin\s+facturación|fatturazione\s+disattivata|senza\s+fatturazione"#
            + #"|cobrança\s+desativada|sem\s+cobrança)"#,
        #"セルフビルド|ソースから(?:ビルド|コンパイル)|課金を?無効"#
            + #"|셀프\s*빌드|소스에서\s*빌드|직접\s*빌드|(?:결제|과금)\s*비활성화"#
            + #"|自行(?:编译|构建)|从源码(?:编译|构建)|(?:禁用|停用|关闭)计费"#
    ]

    private static let compiledForbiddenRegexes: [NSRegularExpression] = forbiddenPatterns.compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }

    private static let loweredForbiddenTokens = forbiddenTokens.map { (token: $0, lowered: $0.lowercased()) }

    private static let substitutionRefRegex = try? NSRegularExpression(pattern: #"%(\d+)\$#@([A-Za-z0-9_]+)@"#)

    private static let placeholderRegex = try? NSRegularExpression(
        pattern: #"%(\d+\$)?(?:[+\-# 0]*\d*(?:\.\d+)?)?(hh|h|ll|l|q|L|z|t|j)?([@dDuUxXoOfeEgGcCsSpFaA])"#
    )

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

    private struct EntryExpectations {
        let placeholders: [Int: String]
        let pluralArgs: Set<Int>
    }

    private static func auditEntry(
        key: String,
        entry: StringCatalogEntry,
        requiredLanguages: [String],
        sourceLanguage: String,
        violations: inout [StringCatalogViolation]
    ) {
        let localizations = entry.localizations ?? [:]
        let sourceLocalization = localizations[sourceLanguage]
        let expectations = EntryExpectations(
            placeholders: sourceLocalization.map {
                effectivePlaceholders(in: $0, fallbackKey: key)
            } ?? extractPlaceholders(from: key),
            pluralArgs: sourceLocalization.map(pluralArgPositions(in:)) ?? []
        )

        for language in requiredLanguages {
            guard let localization = localizations[language] else {
                violations.append(.missingLanguage(key: key, language: language))
                continue
            }
            auditLocalization(
                key: key,
                language: language,
                localization: localization,
                expectations: expectations,
                violations: &violations
            )
        }
    }

    private static func auditLocalization(
        key: String,
        language: String,
        localization: StringCatalogLocalization,
        expectations: EntryExpectations,
        violations: inout [StringCatalogViolation]
    ) {
        let leafValues = collectLeafValues(from: localization)
        if leafValues.isEmpty || leafValues
            .contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            violations.append(.emptyValue(key: key, language: language))
        }
        for text in leafValues {
            scanForbidden(key: key, language: language, text: text, violations: &violations)
        }
        auditPluralForms(
            key: key,
            language: language,
            localization: localization,
            sourcePluralArgs: expectations.pluralArgs,
            violations: &violations
        )
        let actualPlaceholders = effectivePlaceholders(in: localization, fallbackKey: nil)
        if actualPlaceholders != expectations.placeholders {
            violations.append(.placeholderMismatch(key: key, language: language))
        }
    }

    private static func scanForbidden(
        key: String,
        language: String,
        text: String,
        violations: inout [StringCatalogViolation]
    ) {
        let lowered = text.lowercased()
        for (token, loweredToken) in loweredForbiddenTokens where lowered.contains(loweredToken) {
            violations.append(.forbiddenSelfBuildOrWebLink(key: key, language: language, token: token))
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        for regex in compiledForbiddenRegexes {
            if let match = regex.firstMatch(in: text, range: range),
               let swiftRange = Range(match.range, in: text) {
                violations.append(
                    .forbiddenSelfBuildOrWebLink(key: key, language: language, token: String(text[swiftRange]))
                )
            }
        }
    }

    private static func pluralArgPositions(in localization: StringCatalogLocalization) -> Set<Int> {
        var positions: Set<Int> = []
        if localization.variations?.plural != nil {
            positions.insert(1)
        }
        if let unit = localization.stringUnit, let substitutions = localization.substitutions {
            for (refPos, name) in extractSubstitutionRefs(from: unit.value) {
                if let substitution = substitutions[name], substitution.variations?.plural != nil {
                    positions.insert(substitution.argNum ?? refPos)
                }
            }
        }
        return positions
    }

    private static func auditPluralForms(
        key: String,
        language: String,
        localization: StringCatalogLocalization,
        sourcePluralArgs: Set<Int>,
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
        if requiredForms.count > 1, !sourcePluralArgs.isEmpty {
            let coveredArgs = pluralArgPositions(in: localization)
            if !sourcePluralArgs.isSubset(of: coveredArgs) {
                for form in requiredForms {
                    violations.append(.missingPluralForm(key: key, language: language, form: form))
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
        let sanitized = text.replacingOccurrences(of: "%%", with: "")
        guard let regex = substitutionRefRegex else {
            return []
        }
        let range = NSRange(sanitized.startIndex ..< sanitized.endIndex, in: sanitized)
        var results: [(Int, String)] = []
        for match in regex.matches(in: sanitized, range: range) {
            if let posRange = Range(match.range(at: 1), in: sanitized),
               let nameRange = Range(match.range(at: 2), in: sanitized),
               let pos = Int(sanitized[posRange]) {
                results.append((pos, String(sanitized[nameRange])))
            }
        }
        return results
    }

    static func extractPlaceholders(from text: String) -> [Int: String] {
        let sanitized = text.replacingOccurrences(of: "%%", with: "")
        guard let regex = placeholderRegex else {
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
