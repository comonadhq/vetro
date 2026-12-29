import Foundation

public struct RuleCommander: Commander {
    public init() {}

    public func plan(_ order: Order) async -> CommandPlan {
        guard ModelCommander.accepts(order.goal), !order.mentioned.isEmpty else { return .noPlan }
        let calls = Self.calls(for: order.goal, apps: AppNames(order.mentioned))
        return calls.map { .steps(ModelCommander.joined([Order.Option("", $0)], from: order.front.name)) } ?? .noPlan
    }

    private static func calls(for goal: String, apps: AppNames) -> [CapabilityCall]? {
        let lead = #/
            ^(?:(?:i\x20(?:want|need|would\x20like|would\x20love)(?:\x20to\x20(?:see|have|look\x20at|use|open))?
            |let\x20me\x20(?:see|have|use)|get\x20me(?:\x20to)?|take\x20me\x20to|switch\x20me\x20to|go\x20to|show\x20me
            |show|bring\x20up|pull\x20up|give\x20me|have|put|open|arrange|set\x20up)\x20+)+
        /#
        let text = goal.folded().replacing(/[.!?]+$/, with: "")
            .replacing(/^(?:(?:please|could you|can you|would you)[, ]+)+/, with: "")
            .replacing(lead, with: "").replacing(/[ ](?:now|please|again|for me)$/, with: "")
        return pair(text, apps) ?? placed(text, apps) ?? app(text, apps).map { [.openApp($0)] }
    }

    private static func pair(_ text: String, _ apps: AppNames) -> [CapabilityCall]? {
        let beside = /(.+?) (?:next to|beside|alongside|side by side with) (.+)/
        let together = /(.+?) and (.+?) (?:side by side|next to each other|beside each other)/
        if let match = text.wholeMatch(of: together) ?? text.wholeMatch(of: beside),
           let first = app(String(match.1), apps), let second = app(String(match.2), apps), first != second {
            return [.openApp(first), .place(WindowSpot(.left)), .openApp(second), .place(WindowSpot(.right))]
        }
        let two = /(.+?),? (?:and|with|then|,) (.+)/
        guard let match = text.wholeMatch(of: two), let first = placed(String(match.1), apps),
              let second = placed(String(match.2), apps), first.last != second.last else { return nil }
        return first + second
    }

    private static func placed(_ text: String, _ apps: AppNames) -> [CapabilityCall]? {
        guard let match = text.wholeMatch(of: /(.+?) ((?:on|at|to|in|over)[ ].+|full ?screen|left|right)/),
              let name = app(String(match.1), apps), let spot = WindowSpot(place: String(match.2)) else { return nil }
        return [.openApp(name), .place(spot)]
    }

    private static func app(_ said: String, _ apps: AppNames) -> String? {
        apps.names.count <= 4 ? apps.match(said) : nil
    }
}

public struct ChainCommander: Commander {
    private let commanders: [any Commander]

    public init(_ commanders: [any Commander]) {
        self.commanders = commanders
    }

    public func plan(_ order: Order) async -> CommandPlan {
        var last = CommandPlan.noPlan
        for commander in commanders where !Task.isCancelled {
            last = await commander.plan(order)
            if case .steps = last { return last }
        }
        return last
    }
}
