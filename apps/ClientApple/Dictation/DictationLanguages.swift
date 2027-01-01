import Foundation

struct DictationLanguages: Equatable, Sendable {
    static let most = 2
    private static let storageKey = "uk.co.comonad.vetro.client.dictationLanguages"
    private static let languagesWithNoSpaces: Set<String> = ["ja", "zh", "yue", "th"]

    let names: [String]

    init(_ names: [String] = []) {
        var kept: [String] = []
        for name in names where Self.code(of: name) != nil && !kept.contains(name) {
            kept.append(name)
        }
        self.names = Array(kept.prefix(Self.most))
    }

    var active: String? {
        names.first
    }

    var next: String? {
        names.count == Self.most ? names.last : nil
    }

    var switched: Self {
        Self(names.reversed())
    }

    func adding(_ name: String) -> Self {
        guard names.contains(name) || names.count < Self.most else {
            return self
        }
        return Self([name] + names.filter { $0 != name })
    }

    func removing(_ name: String) -> Self {
        names.count > 1 ? Self(names.filter { $0 != name }) : self
    }

    func unused(in reserved: [String], for name: String) -> [String] {
        reserved.filter { $0 != name && !names.contains($0) }
    }

    var chipText: String? {
        guard let active, let next else {
            return nil
        }
        let codes = [active, next].map { Self.code(of: $0) ?? $0 }
        let regions = [active, next].map { Locale(identifier: $0).region?.identifier }
        guard codes[0] == codes[1], let region = regions[0], region != regions[1] else {
            return codes[0].uppercased()
        }
        return region
    }

    static func load(from defaults: UserDefaults?) -> Self {
        Self(defaults?.stringArray(forKey: storageKey) ?? [])
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(names, forKey: Self.storageKey)
    }

    static func spaced(_ text: String, after previous: Character?, in name: String) -> String {
        guard let previous, let first = text.first,
              !previous.isWhitespace, !first.isWhitespace, !first.isPunctuation,
              !languagesWithNoSpaces.contains(code(of: name) ?? "")
        else {
            return text
        }
        return " " + text
    }

    static func title(of name: String, in locale: Locale = .current) -> String {
        locale.localizedString(forIdentifier: name) ?? name
    }

    private static func code(of name: String) -> String? {
        let code = Locale(identifier: name).language.languageCode
        return code?.isISOLanguage == true ? code?.identifier : nil
    }
}

struct DictationCatalog: Equatable, Sendable {
    let supported: [String]
    let installed: Set<String>
    let phoneLanguage: String?

    func chosen(from stored: DictationLanguages) -> DictationLanguages {
        stored.names.isEmpty ? DictationLanguages([phoneLanguage].compactMap(\.self)) : stored
    }

    func suggested(for stored: DictationLanguages) -> [String] {
        let chosen = chosen(from: stored).names
        let others = supported.filter { installed.contains($0) || $0 == phoneLanguage }
        return chosen + others.filter { !chosen.contains($0) }.sorted(by: Self.byTitle)
    }

    func more(for stored: DictationLanguages) -> [String] {
        let suggested = Set(suggested(for: stored))
        return supported.filter { !suggested.contains($0) }.sorted(by: Self.byTitle)
    }

    private static func byTitle(_ first: String, _ second: String) -> Bool {
        DictationLanguages.title(of: first).localizedStandardCompare(DictationLanguages.title(of: second))
            == .orderedAscending
    }
}

enum DictationDownload: Equatable, Sendable {
    case asking(String)
    case running(String, percent: Int)
    case ready(String)
    case failed(String)

    var banner: ClientDictationBanner? {
        switch self {
        case .asking: nil
        case let .running(name, percent):
            .localized("Downloading \(DictationLanguages.title(of: name)) (\(percent)%)")
        case .ready, .failed: endSentence.map(ClientDictationBanner.localized)
        }
    }

    var readySentence: LocalizedStringResource? {
        switch self {
        case .asking, .running, .failed: nil
        case let .ready(name): "\(DictationLanguages.title(of: name)) is ready."
        }
    }

    var endSentence: LocalizedStringResource? {
        switch self {
        case .asking, .running: nil
        case let .ready(name):
            "\(DictationLanguages.title(of: name)) is ready. Tap to speak."
        case let .failed(name):
            "\(DictationLanguages.title(of: name)) did not download. Check the network and try again."
        }
    }
}
