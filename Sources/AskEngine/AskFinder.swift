import CoreProtocol

public enum AskMethod: Equatable, Sendable {
    case exactName
    case model
}

public enum AskFinding: Equatable, Sendable {
    case step(ScreenControl, AskAction, AskMethod)
    case choose([ScreenControl], AskMethod)
    case needsText(ScreenControl, AskMethod)
    case alreadySet(ScreenControl)
    case finger(ScreenControl, AskMethod)
    case nothing
    case unclear
    case stop
    case modelNotReady(AskModelState)
    case modelRefused
}

public struct AskFinder: Sendable {
    public static let mostNames = 100
    public static let mostChoices = 5
    private static let answersToAgree = 3

    private let model: (any AskModel)?

    public init(model: (any AskModel)?) {
        self.model = model
    }

    public static func canNameButton(_ request: String) -> Bool {
        let words = AskWords(request)
        return words.typedText == nil && !words.isStop && !words.isRefusal && !words.words.isEmpty
    }

    public func find(_ request: String, in reading: ScreenReading) async -> AskFinding {
        let words = AskWords(request)
        guard !words.isStop else {
            return .stop
        }
        let usable = reading.controls.filter { words.typedText == nil || $0.kind == .field }
        let named = usable.filter { words.namesExactly($0.name) }
        let exact = named.filter { one in !named.contains { Self.wins($0, over: one) } }
        guard exact.isEmpty else {
            return settle(exact, words: words, method: .exactName, reading: reading)
        }
        guard !words.words.isEmpty, !words.isRefusal else {
            return .unclear
        }
        let query = words.typedText == nil ? request : words.words.joined(separator: " ")
        return await ask(query, words: words, among: usable, reading: reading)
    }

    public func finish(
        _ request: String,
        with control: ScreenControl,
        method: AskMethod,
        in reading: ScreenReading
    ) -> AskFinding {
        propose(control, wish: AskWords(request).wish(for: control.name), method: method, reading: reading)
    }

    public static func needsFinger(_ control: ScreenControl, in reading: ScreenReading) -> Bool {
        switch control.kind {
        case .field:
            false
        case .tab, .onOffSwitch, .menu:
            control.isMadeByPage || KnownSteps.isGuarded(control.name)
        case .button, .link:
            reading.isQuestion || reading.hasWebContent || !reading.isComplete || !KnownSteps.isHarmless(control.name)
        }
    }

    private func ask(
        _ request: String,
        words: AskWords,
        among controls: [ScreenControl],
        reading: ScreenReading
    ) async -> AskFinding {
        guard let model else {
            return .nothing
        }
        guard model.state == .ready else {
            return .modelNotReady(model.state)
        }
        let own = controls.filter { !$0.isInWebPage } + controls.filter(\.isInWebPage)
        let list = Array(own.prefix(Self.mostNames))
        let names = Dictionary(grouping: list, by: Self.label)
        let order = list.map(Self.label).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !order.isEmpty else {
            return .nothing
        }
        do {
            let answers = try await answers(of: model, to: request, from: order, app: reading.app.name)
            let picked = answers.compactMap(\.self).flatMap { names[$0] ?? [] }
            let first = answers.first.flatMap(\.self)
            let isSure = answers.count == Self.answersToAgree && answers.allSatisfy { $0 == first }
            guard isSure, own.count == list.count, reading.isComplete else {
                return choices(picked, method: .model)
            }
            return picked.isEmpty ? .nothing : settle(
                names[first ?? ""] ?? [],
                words: words,
                method: .model,
                reading: reading
            )
        } catch {
            return .modelRefused
        }
    }

    private func answers(
        of model: any AskModel,
        to request: String,
        from order: [String],
        app: String
    ) async throws(AskModelFailure) -> [String?] {
        let middle = order.count / 2
        var answers: [String?] = []
        for names in [order, order.reversed(), Array(order[middle...] + order[..<middle])] {
            guard !Task.isCancelled else { throw .failed }
            try await answers.append(model.pick(from: names, for: request, in: app))
            if answers.last != answers.first {
                break
            }
        }
        return answers
    }

    private func settle(
        _ controls: [ScreenControl],
        words: AskWords,
        method: AskMethod,
        reading: ScreenReading
    ) -> AskFinding {
        guard controls.count == 1, let control = controls.first, reading.isComplete else {
            return choices(controls, method: method)
        }
        return propose(control, wish: words.wish(for: control.name), method: method, reading: reading)
    }

    private func propose(
        _ control: ScreenControl,
        wish: AskAction,
        method: AskMethod,
        reading: ScreenReading
    ) -> AskFinding {
        guard !Self.needsFinger(control, in: reading) else {
            return .finger(control, method)
        }
        switch (wish, control.kind) {
        case let (.type(text), .field): return .step(control, .type(text), method)
        case (.type, _): return .unclear
        case (_, .field): return .needsText(control, method)
        case (_, .onOffSwitch): return turn(control, wish: wish, method: method)
        case (.press, _), (.turnOn, _), (.turnOff, _): return .step(control, .press, method)
        }
    }

    private func turn(_ control: ScreenControl, wish: AskAction, method: AskMethod) -> AskFinding {
        guard let isOn = control.isOn else {
            return .finger(control, method)
        }
        let wanted = wish == .press ? !isOn : wish == .turnOn
        return isOn == wanted ? .alreadySet(control) : .step(control, wanted ? .turnOn : .turnOff, method)
    }

    private func choices(_ controls: [ScreenControl], method: AskMethod) -> AskFinding {
        var seen: Set<Int> = []
        let each = controls.filter { seen.insert($0.id).inserted }
        return each.isEmpty ? .nothing : .choose(Array(each.prefix(Self.mostChoices)), method)
    }

    private static func wins(_ control: ScreenControl, over other: ScreenControl) -> Bool {
        let (own, their) = (AskWords.lengths(of: control.name), AskWords.lengths(of: other.name))
        guard !control.isInWebPage else {
            return other.isInWebPage && own.withoutFillers > their.withoutFillers
        }
        return own.withoutFillers > their.withoutFillers
            || own.withoutFillers == their.withoutFillers && own.full > their.full
    }

    private static func label(_ control: ScreenControl) -> String {
        "\(control.name) (\(control.isInWebPage ? "web page " : "")\(control.kind.word))"
    }
}

private extension AskTargetKind {
    var word: String {
        switch self {
        case .button: "button"
        case .link: "link"
        case .tab: "tab"
        case .onOffSwitch: "switch"
        case .menu: "menu"
        case .field: "text field"
        }
    }
}
