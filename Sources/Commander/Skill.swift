public struct Skill: Equatable, Identifiable, Sendable {
    public struct App: Equatable, Sendable {
        public let bundleID: String
        public let name: String

        public init(_ bundleID: String, name: String) {
            self.bundleID = bundleID
            self.name = name
        }
    }

    public struct Task: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String
        let phrases: [Phrase]
        let steps: [Step]

        public var example: String {
            guard let phrase = phrases.first else { return title }
            return phrase.parts.map { part in
                switch part {
                case let .word(word): word
                case let .slot(name): "‹\(name)›"
                }
            }.joined(separator: " ")
        }

        public var capabilities: [Capability] {
            var seen: Set<Capability> = []
            return steps.map(\.capability).filter { seen.insert($0).inserted }
        }
    }

    enum Text: Equatable, Sendable {
        case fixed(String)
        case localized([String: String])

        var all: [String] {
            switch self {
            case let .fixed(text): [text]
            case let .localized(texts): Array(texts.values)
            }
        }

        func value(in languages: [String]) -> String? {
            switch self {
            case let .fixed(text): return text
            case let .localized(texts):
                for language in languages {
                    if let text = texts[language] ?? texts[String(language.prefix { $0 != "-" })] { return text }
                }
                return texts["en"]
            }
        }
    }

    enum Step: Equatable, Sendable {
        case open(App)
        case menu(Text)
        case press(Text)
        case locate(Text)
        case turn(Text, on: Bool)
        case type(slot: String, field: Text?)
        case place(WindowSpot)
        case scroll(down: Bool)
        case read
        case visit(host: String, path: String, parameter: String?, slot: String?)

        var capability: Capability {
            switch self {
            case .open: .openApp
            case .menu: .runMenu
            case .press: .press
            case .locate: .locate
            case .turn: .turnSwitch
            case .type: .typeText
            case .place: .placeWindow
            case .scroll: .scroll
            case .read: .readWindow
            case .visit: .openSite
            }
        }
    }

    public let id: String
    public let name: String
    public let summary: String
    public let apps: [App]
    public let sites: [String]
    public let capabilities: Set<Capability>
    public let tasks: [Task]

    public var scope: SkillScope {
        SkillScope(apps: Set(apps.map(\.bundleID)), sites: Set(sites), capabilities: capabilities)
    }
}

public struct SkillScope: Equatable, Sendable {
    public let apps: Set<String>
    public let sites: Set<String>
    public let capabilities: Set<Capability>

    public func permits(_ capability: Capability, in bundleID: String) -> Bool {
        guard capabilities.contains(capability) else { return false }
        return capability == .openApp || capability == .openSite || apps.contains(bundleID)
    }
}

public struct SkillRun: Equatable, Sendable {
    public let skill: String
    public let title: String
    public let calls: [CapabilityCall]
    public let scope: SkillScope

    public var steps: [PlannedStep] { calls.map { PlannedStep($0, scope: scope) } }
}

public struct SkillBook: Equatable, Sendable {
    public let skills: [Skill]
    private let languages: [String]

    public init(_ skills: [Skill], languages: [String] = ["en"]) {
        self.skills = skills
        self.languages = languages
    }

    public func run(for said: String, front: FrontPlace) -> SkillRun? {
        let request = said.trimmingWhitespace().replacing(/[.!?]+$/, with: "")
        for skill in ranked(front) {
            for task in skill.tasks {
                for phrase in task.phrases {
                    guard let slots = phrase.match(request),
                          let calls = calls(for: task, of: skill, with: slots, front: front) else { continue }
                    return SkillRun(skill: skill.name, title: task.title, calls: calls, scope: skill.scope)
                }
            }
        }
        return nil
    }

    public static func knows(_ name: String, for capability: Capability, in bundleID: String) -> Bool {
        builtIn.filter { skill in skill.apps.contains { $0.bundleID == bundleID } }
            .flatMap(\.tasks).flatMap(\.steps).filter { $0.capability == capability }.contains { step in
                switch step {
                case let .menu(names), let .press(names): names.all.contains(name)
                default: false
                }
            }
    }

    public func offers(for front: FrontPlace, naming apps: [String]) -> [SkillRun] {
        let named = Set(apps.map { $0.folded() })
        return skills.filter { skill in
            skill.apps.contains { $0.bundleID == front.bundleID || named.contains($0.name.folded()) }
        }.flatMap { skill in
            skill.tasks.compactMap { task in
                calls(for: task, of: skill, with: [:], front: front).map {
                    SkillRun(skill: skill.name, title: task.title, calls: $0, scope: skill.scope)
                }
            }
        }
    }

    private func ranked(_ front: FrontPlace) -> [Skill] {
        let own = skills.filter { skill in skill.apps.contains { $0.bundleID == front.bundleID } }
        return own + skills.filter { !own.contains($0) }
    }

    private func calls(
        for task: Skill.Task, of skill: Skill, with slots: [String: String], front: FrontPlace
    ) -> [CapabilityCall]? {
        let isThere = skill.apps.contains { $0.bundleID == front.bundleID }
        if !isThere, let first = task.steps.first {
            switch first {
            case .open, .visit: break
            default: return nil
            }
        }
        var calls: [CapabilityCall] = []
        for step in task.steps {
            if case let .open(app) = step, app.bundleID == front.bundleID, calls.isEmpty { continue }
            guard let call = call(for: step, with: slots) else { return nil }
            calls.append(call)
        }
        return calls.isEmpty ? nil : calls
    }

    fileprivate func call(for step: Skill.Step, with slots: [String: String]) -> CapabilityCall? {
        switch step {
        case let .open(app): return .openApp(app.name)
        case let .menu(title): return title.value(in: languages).map(CapabilityCall.menu)
        case let .press(name): return name.value(in: languages).map(CapabilityCall.press)
        case let .locate(name): return name.value(in: languages).map(CapabilityCall.locate)
        case let .turn(name, on): return name.value(in: languages).map { .turn($0, on: on) }
        case let .type(slot, field):
            guard let text = slots[slot] else { return nil }
            return .type(text, field: field?.value(in: languages))
        case let .place(spot): return .place(spot)
        case let .scroll(down): return .scroll(down: down)
        case .read: return .read("Read this window")
        case let .visit(host, path, parameter, slot):
            let query = slot.flatMap { slots[$0] }
            guard slot == nil || query != nil else { return nil }
            return SkillAddress.make(host: host, path: path, parameter: parameter, query: query)
                .map(CapabilityCall.visit)
        }
    }
}

public extension Skill {
    var renderings: [[String]] {
        let languages = Set(tasks.flatMap(\.steps).flatMap(\.languages) + ["en"]).sorted()
        return languages.flatMap { language in
            let book = SkillBook([self], languages: [language])
            return tasks.map { task in
                let slots = Dictionary(uniqueKeysWithValues: (task.phrases.first?.slots ?? []).map { ($0, "sample") })
                return task.steps.compactMap { book.call(for: $0, with: slots)?.words }
            }
        }
    }
}

private extension Skill.Step {
    var languages: [String] {
        switch self {
        case let .menu(name), let .press(name), let .locate(name), let .turn(name, _): name.languages
        case let .type(_, field): field?.languages ?? []
        case .open, .place, .scroll, .read, .visit: []
        }
    }
}

private extension Skill.Text {
    var languages: [String] {
        if case let .localized(texts) = self { Array(texts.keys) } else { [] }
    }
}
