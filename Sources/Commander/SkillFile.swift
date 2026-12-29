import AskEngine
import CoreProtocol
import Foundation

public enum SkillProblem: Error, Equatable, Sendable {
    case tooLarge, unreadable, unknownFormat
    case name(String)
    case app(String)
    case site(String)
    case unknownCapability(String)
    case missingPermission(Capability)
    case step(String)
    case phrase(String)
    case fixedText
    case guarded(String)

    public var message: String {
        switch self {
        case .tooLarge: "This file is too large for a skill."
        case .unreadable: "This file is not a Vetro skill. Check its JSON."
        case .unknownFormat: "This skill needs a newer version of Vetro."
        case let .name(value): "“\(value)” is not a valid name. Use letters, numbers and spaces."
        case let .app(value): "A skill cannot use the app “\(value)”."
        case let .site(value): "A skill cannot open the address “\(value)”."
        case let .unknownCapability(value): "Vetro does not know the permission “\(value)”."
        case let .missingPermission(value): "The skill uses “\(value.title)” and does not ask for it."
        case let .step(value): "The task “\(value)” has a step that is not complete."
        case let .phrase(value): "The phrase “\(value)” is not valid."
        case .fixedText: "A skill can add only the words that you say."
        case let .guarded(value): "“\(value)” always stays with you, so a skill cannot use it."
        }
    }
}

public extension Skill {
    static let largestFile = 65536
    static let format = 1

    init(json data: Data) throws(SkillProblem) {
        guard data.count <= Self.largestFile else { throw .tooLarge }
        guard let file = try? JSONDecoder().decode(SkillFile.self, from: data) else { throw .unreadable }
        guard file.format == Self.format else { throw .unknownFormat }
        try self.init(file)
    }

    private init(_ file: SkillFile) throws(SkillProblem) {
        guard file.id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil else { throw .name(file.id) }
        id = file.id
        name = try Self.checked(file.name)
        summary = try Self.checked(file.summary ?? file.name, longest: 160)
        var apps: [App] = []
        for (bundleID, title) in file.apps.sorted(by: { $0.key < $1.key }) {
            guard bundleID.wholeMatch(of: /[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/) != nil,
                  !ProtectedApps.isNeverAsked(bundleID) else { throw .app(bundleID) }
            try apps.append(App(bundleID, name: Self.single(title)))
        }
        guard apps.count <= 8 else { throw .app(file.name) }
        self.apps = apps
        sites = file.sites ?? []
        for site in sites where !SkillAddress.isHost(site) { throw .site(site) }
        var capabilities: Set<Capability> = []
        for value in file.permissions {
            guard let capability = Capability(rawValue: value) else { throw .unknownCapability(value) }
            capabilities.insert(capability)
        }
        self.capabilities = capabilities
        guard (1 ... 40).contains(file.tasks.count), Set(file.tasks.map(\.id)).count == file.tasks.count else {
            throw .step(file.name)
        }
        var tasks: [Task] = []
        for task in file.tasks {
            try tasks.append(Self.task(task, apps: apps, sites: file.sites ?? [], capabilities: capabilities))
        }
        self.tasks = tasks
    }

    private static func task(
        _ file: SkillFile.Task, apps: [App], sites: [String], capabilities: Set<Capability>
    ) throws(SkillProblem) -> Task {
        let title = try checked(file.title)
        guard (1 ... 12).contains(file.say.count), (1 ... 8).contains(file.steps.count) else { throw .step(title) }
        var phrases: [Phrase] = []
        for text in file.say {
            guard let phrase = Phrase(text), phrase.slots.count <= 3 else { throw .phrase(text) }
            phrases.append(phrase)
        }
        guard let slots = phrases.first.map({ Set($0.slots) }), phrases.allSatisfy({ Set($0.slots) == slots }) else {
            throw .phrase(file.say.last ?? title)
        }
        let reader = SkillStepReader(task: title, slots: slots, apps: apps, sites: sites)
        var steps: [Step] = []
        for item in file.steps {
            guard let capability = Capability(rawValue: item.action) else { throw .unknownCapability(item.action) }
            guard capabilities.contains(capability) else { throw .missingPermission(capability) }
            try steps.append(reader.step(item, as: capability))
        }
        return Task(id: file.id, title: title, phrases: phrases, steps: steps)
    }

    static func single(_ name: String) throws(SkillProblem) -> String {
        let joined = /\b(?:then|dann|luego|puis|poi|depois|actually|i mean|instead)\b|然后|次に|그다음/
        let next = name.folded().firstMatch(of: /\band (.+)/).map { FollowUp.startsWithVerb(String($0.1)) }
        guard name.folded().firstMatch(of: joined) == nil, next != true else { throw .name(name) }
        return try checked(name)
    }

    static func checked(_ text: String, longest: Int = 64) throws(SkillProblem) -> String {
        let quotes: Set<Character> = ["“", "”", "\"", "„", "«", "»", ";"]
        guard !text.trimmingWhitespace().isEmpty, text.trimmingWhitespace() == text, text.count <= longest,
              !text.contains(where: { $0.isNewline || quotes.contains($0) }),
              !text.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || $0.properties.isBidiControl
              }) else { throw .name(String(text.prefix(40))) }
        return text
    }
}

private struct SkillStepReader {
    let task: String
    let slots: Set<String>
    let apps: [Skill.App]
    let sites: [String]

    func step(_ item: SkillFile.Step, as capability: Capability) throws(SkillProblem) -> Skill.Step {
        switch capability {
        case .openApp:
            guard let app = apps.first(where: { $0.bundleID == item.app }) else { throw .app(item.app ?? task) }
            return .open(app)
        case .runMenu, .press, .locate: return try named(item, as: capability)
        case .turnSwitch: return try .turn(control(item.name), on: choice(item.state, "on", "off"))
        case .typeText: return try text(item)
        case .placeWindow:
            guard let place = item.place, let spot = WindowSpot(place: place) else { throw .step(task) }
            return .place(spot)
        case .scroll: return try .scroll(down: choice(item.direction, "down", "up"))
        case .readWindow: return .read
        case .openSite: return try site(item)
        case .focusWindow: throw .step(task)
        }
    }

    private func named(_ item: SkillFile.Step, as capability: Capability) throws(SkillProblem) -> Skill.Step {
        let name = try control(item.name)
        return capability == .runMenu ? .menu(name) : capability == .press ? .press(name) : .locate(name)
    }

    private func choice(_ value: String?, _ yes: String, _ no: String) throws(SkillProblem) -> Bool {
        guard value == yes || value == no else { throw .step(task) }
        return value == yes
    }

    private func text(_ item: SkillFile.Step) throws(SkillProblem) -> Skill.Step {
        guard let slot = slot(item.text), slots.contains(slot) else { throw .fixedText }
        guard let field = item.field else { return .type(slot: slot, field: nil) }
        return try .type(slot: slot, field: control(field))
    }

    private func site(_ item: SkillFile.Step) throws(SkillProblem) -> Skill.Step {
        guard let host = item.site, sites.contains(host) else { throw .site(item.site ?? task) }
        let value = slot(item.text)
        let path = item.path ?? "/"
        guard (item.text == nil) == (item.query == nil), item.text == nil || value.map(slots.contains) == true,
              SkillAddress.make(host: host, path: path, parameter: item.query, query: value) != nil
        else { throw .site(host) }
        return .visit(host: host, path: path, parameter: item.query, slot: value)
    }

    private func control(_ text: SkillFile.Text?) throws(SkillProblem) -> Skill.Text {
        guard let text else { throw .step(task) }
        let value: Skill.Text = switch text {
        case let .one(name): .fixed(name)
        case let .many(names): .localized(names)
        }
        if case let .localized(names) = value, names["en"] == nil { throw .step(task) }
        for name in value.all {
            _ = try Skill.single(name)
            if AskFinder.staysWithPerson(name) { throw .guarded(name) }
        }
        return value
    }

    private func slot(_ text: String?) -> String? {
        text?.wholeMatch(of: /\{([a-z]{1,16})\}/).map { String($0.1) }
    }
}

struct SkillFile: Decodable {
    enum Text: Decodable {
        case one(String), many([String: String])

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let name = try? value.decode(String.self) {
                self = .one(name)
            } else {
                self = try .many(value.decode([String: String].self))
            }
        }
    }

    struct Task: Decodable {
        let id: String
        let title: String
        let say: [String]
        let steps: [Step]
    }

    typealias Step = SkillFileStep

    let format: Int
    let id: String
    let name: String
    let summary: String?
    let apps: [String: String]
    let sites: [String]?
    let permissions: [String]
    let tasks: [Task]
}

enum SkillAddress {
    static func isHost(_ host: String) -> Bool {
        let label = /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count > 1 && host.count <= 253 && !host.hasSuffix(".local")
            && labels.allSatisfy { !$0.hasPrefix("xn--") && $0.wholeMatch(of: label) != nil }
            && labels.last?.contains(where: \.isLetter) == true
    }

    static func make(host: String, path: String, parameter: String?, query: String?) -> String? {
        guard isHost(host), path.wholeMatch(of: /\/[A-Za-z0-9\/._-]*/) != nil, !path.contains("..") else { return nil }
        var address = URLComponents()
        address.scheme = "https"
        address.host = host
        address.path = path
        if let parameter {
            guard parameter.wholeMatch(of: /[a-z_]{1,32}/) != nil, let query else { return nil }
            address.queryItems = [URLQueryItem(name: parameter, value: query)]
            address.percentEncodedQuery = address.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: ";", with: "%3B")
        }
        return address.string
    }
}

struct SkillFileStep: Decodable {
    let action: String
    let app: String?
    let name: SkillFile.Text?
    let state: String?
    let text: String?
    let field: SkillFile.Text?
    let place: String?
    let direction: String?
    let site: String?
    let path: String?
    let query: String?

    enum CodingKeys: String, CodingKey {
        case action = "do"
        case app, name, state, text, field, place, direction, site, path, query
    }
}
