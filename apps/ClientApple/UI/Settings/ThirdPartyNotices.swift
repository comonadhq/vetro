import Foundation

enum ThirdPartyNoticeCategory: String, Codable, CaseIterable, Equatable, Sendable {
    case app
    case specification
    case goRuntime
    case goModule
    case swiftPackage
}

struct ThirdPartyNoticeEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let version: String
    let license: String
    let category: ThirdPartyNoticeCategory
    let notice: String
    let sourceModule: String?
    let licenseText: String
}

enum ThirdPartyNoticeLoadError: Error, Equatable, Sendable {
    case resourceMissing
    case unreadableData
    case invalidJSON
}

struct ThirdPartyNoticeCatalog: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let goVersion: String
    let entries: [ThirdPartyNoticeEntry]
    let unlinkedGoModules: [String]
    let unlinkedSwiftPackages: [String]

    init(
        schemaVersion: Int,
        goVersion: String,
        entries: [ThirdPartyNoticeEntry],
        unlinkedGoModules: [String],
        unlinkedSwiftPackages: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.goVersion = goVersion
        self.entries = entries
        self.unlinkedGoModules = unlinkedGoModules
        self.unlinkedSwiftPackages = unlinkedSwiftPackages
    }

    static let empty = Self(
        schemaVersion: 1,
        goVersion: "",
        entries: [],
        unlinkedGoModules: [],
        unlinkedSwiftPackages: []
    )

    static func load(from bundle: Bundle = .main) throws(ThirdPartyNoticeLoadError) -> Self {
        guard let url = bundle.url(forResource: "ThirdPartyNotices", withExtension: "json") else {
            throw .resourceMissing
        }
        guard let data = try? Data(contentsOf: url) else {
            throw .unreadableData
        }
        guard let decoded = try? JSONDecoder().decode(Self.self, from: data) else {
            throw .invalidJSON
        }
        return decoded
    }

    var primaryEntries: [ThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: true
            case .goRuntime, .goModule, .swiftPackage: false
            }
        }
    }

    var thirdPartyEntries: [ThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: false
            case .goRuntime, .goModule, .swiftPackage: true
            }
        }
    }

    func filteredThirdPartyEntries(matching query: String) -> [ThirdPartyNoticeEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return thirdPartyEntries
        }
        return thirdPartyEntries.filter { entry in
            let fields = [entry.name, entry.version, entry.license, entry.notice]
                + (entry.sourceModule.map { [$0] } ?? [])
            return fields.contains { $0.localizedStandardContains(needle) }
        }
    }
}
