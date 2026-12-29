import AskEngine

public struct Order: Sendable {
    public static let mostOptions = 32

    public struct Option: Equatable, Sendable {
        public let title: String
        public let calls: [CapabilityCall]
        public let scope: SkillScope?

        public init(_ title: String, _ calls: [CapabilityCall], scope: SkillScope? = nil) {
            self.title = title
            self.calls = calls
            self.scope = scope
        }
    }

    public let goal: String
    public let front: FrontPlace
    public let options: [Option]
    public let mentioned: [String]

    public init(_ goal: String, front: FrontPlace, apps: AppNames, skills: SkillBook, controls: [String] = []) {
        self.goal = goal
        self.front = front
        mentioned = Array(apps.mentioned(in: goal).prefix(4))
        var options = mentioned.filter { $0 != front.name }.map { Option("Open \($0)", [.openApp($0)]) }
        options += skills.offers(for: front, naming: mentioned).map {
            Option("\($0.skill): \($0.title)", $0.calls, scope: $0.scope)
        }
        for app in mentioned {
            let open: [CapabilityCall] = app == front.name ? [] : [.openApp(app)]
            options += [
                Option("Put \(app) on the left half", open + [.place(WindowSpot(.left))]),
                Option("Put \(app) on the right half", open + [.place(WindowSpot(.right))]),
                Option("Make \(app) fill the display", open + [.place(WindowSpot(.fill))])
            ]
        }
        options += [
            Option("Read the text in the window", [.read("Read this window")]),
            Option("Scroll down", [.scroll(down: true)]),
            Option("Scroll up", [.scroll(down: false)])
        ]
        if mentioned.isEmpty {
            options += [
                Option("Put the window on the left half", [.place(WindowSpot(.left))]),
                Option("Put the window on the right half", [.place(WindowSpot(.right))]),
                Option("Make the window fill the display", [.place(WindowSpot(.fill))]),
                Option("Center the window", [.place(WindowSpot(.center))])
            ]
        }
        options += controls.map { Option($0, [.press($0)]) }
        var seen: Set<String> = []
        self.options = Array(options.filter { seen.insert($0.title).inserted }.prefix(Self.mostOptions))
    }
}

public struct PlannedStep: Equatable, Sendable {
    public let call: CapabilityCall
    public let scope: SkillScope?

    public init(_ call: CapabilityCall, scope: SkillScope? = nil) {
        self.call = call
        self.scope = scope
    }
}

public enum CommandPlan: Equatable, Sendable {
    case steps([PlannedStep])
    case noPlan
    case refused

    public var calls: [CapabilityCall]? {
        if case let .steps(steps) = self { steps.map(\.call) } else { nil }
    }
}

public protocol Commander: Sendable {
    func plan(_ order: Order) async -> CommandPlan
}

public struct ModelCommander: Commander {
    public typealias Choose = @Sendable (_ goal: String, _ options: [String]) async throws -> [String]

    public static let mostChoices = 6
    private let choose: Choose

    public init(choose: @escaping Choose) {
        self.choose = choose
    }

    public static func accepts(_ goal: String) -> Bool {
        guard goal.utf8.count <= 512, AskFinder.canNameButton(goal), !AskFinder.staysWithPerson(goal) else {
            return false
        }
        let unsupported = /\b(?:type|write|paste|email|reply|download|install|upload|post|log ?in|sign ?in|order)\b/
        return !goal.contains(unsupported.ignoresCase()) && !goal.contains(/["“”]|:\/\//)
    }

    public func plan(_ order: Order) async -> CommandPlan {
        guard Self.accepts(order.goal) else { return .refused }
        guard !order.mentioned.isEmpty, let first = await answer(order, reversed: false),
              let second = await answer(order, reversed: true), first == second else { return .noPlan }
        return .steps(first)
    }

    private func answer(_ order: Order, reversed: Bool) async -> [PlannedStep]? {
        let titles = order.options.map(\.title)
        guard !titles.isEmpty, !Task.isCancelled,
              let names = try? await choose(order.goal, reversed ? titles.reversed() : titles), !Task.isCancelled,
              (1 ... Self.mostChoices).contains(names.count), Set(names).count == names.count,
              names.allSatisfy(titles.contains) else { return nil }
        let picked = names.compactMap { title in order.options.first { $0.title == title } }
        guard Self.isConsistent(picked), !Self.isStranded(picked), Self.covers(order, with: picked) else { return nil }
        return Self.joined(picked, from: order.front.name)
    }

    static func joined(_ options: [Order.Option], from front: String) -> [PlannedStep] {
        var app = front
        return options.flatMap { option in option.calls.map { PlannedStep($0, scope: option.scope) } }.filter { step in
            guard case let .openApp(name) = step.call else { return true }
            defer { app = name }
            return name != app
        }
    }

    private static func isStranded(_ options: [Order.Option]) -> Bool {
        var hasMoved = false
        for option in options {
            let opens = option.calls.contains { $0.capability == .openApp }
            let startsInFront = option.calls.first
                .map { $0.capability != .openApp && $0.capability != .openSite } == true
            if option.scope != nil, startsInFront, hasMoved { return true }
            hasMoved = hasMoved || opens
        }
        return false
    }

    private static func covers(_ order: Order, with options: [Order.Option]) -> Bool {
        let opened = Set(options.flatMap(\.calls).compactMap { call in
            if case let .openApp(name) = call { name } else { nil }
        })
        return order.mentioned.allSatisfy { $0 == order.front.name || opened.contains($0) }
    }

    private static func isConsistent(_ options: [Order.Option]) -> Bool {
        var places: [String: Int] = [:]
        var scrolls: Set<Bool> = []
        var app = ""
        for call in options.flatMap(\.calls) {
            switch call {
            case let .openApp(name): app = name
            case .place: places[app, default: 0] += 1
            case let .scroll(down, _): scrolls.insert(down)
            default: break
            }
        }
        return places.values.allSatisfy { $0 == 1 } && scrolls.count < 2
    }
}
