import Foundation

enum HostThirdPartyNoticeCategory: String, Codable, CaseIterable, Equatable, Sendable {
    case app
    case specification
    case method
    case goRuntime
    case goModule
    case swiftPackage
    case optionalTool
    case optionalModel

    var sectionTitle: String {
        switch self {
        case .app: "Vetro for Mac"
        case .specification: "Specifications"
        case .method: "Methods"
        case .goRuntime: "Runtime"
        case .goModule: "Linked Go Modules"
        case .swiftPackage: "Frameworks"
        case .optionalTool: "Optional Tools"
        case .optionalModel: "Optional Models"
        }
    }
}

struct HostThirdPartyNoticeEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let version: String
    let license: String
    let category: HostThirdPartyNoticeCategory
    let notice: String
    let sourceModule: String?
    let licenseText: String
}

enum HostThirdPartyNoticeLoadError: Error, Equatable, Sendable {
    case resourceMissing
    case unreadableData
    case invalidJSON
}

struct HostThirdPartyNoticeCatalog: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let goVersion: String
    let entries: [HostThirdPartyNoticeEntry]
    let unlinkedGoModules: [String]
    let unlinkedSwiftPackages: [String]

    init(
        schemaVersion: Int,
        goVersion: String,
        entries: [HostThirdPartyNoticeEntry],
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

    static func load(from bundle: Bundle = .main) throws(HostThirdPartyNoticeLoadError) -> Self {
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

    var primaryEntries: [HostThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: true
            case .method, .goRuntime, .goModule, .swiftPackage, .optionalTool, .optionalModel: false
            }
        }
    }

    var thirdPartyEntries: [HostThirdPartyNoticeEntry] {
        entries.filter { entry in
            switch entry.category {
            case .app, .specification: false
            case .method, .goRuntime, .goModule, .swiftPackage, .optionalTool, .optionalModel: true
            }
        }
    }

    var linkedGoModuleCount: Int {
        entries.count { $0.category == .goModule }
    }

    func filteredEntries(matching query: String) -> [HostThirdPartyNoticeEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return entries
        }
        return entries.filter { entry in
            let fields = [entry.name, entry.version, entry.license, entry.notice]
                + (entry.sourceModule.map { [$0] } ?? [])
            return fields.contains { $0.localizedStandardContains(needle) }
        }
    }
}
