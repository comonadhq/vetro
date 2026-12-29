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
    private let onlyExact: Bool

    public init(model: (any AskModel)?, onlyExact: Bool = false) {
        self.model = model
        self.onlyExact = onlyExact
    }

    public static func canNameButton(_ request: String) -> Bool {
        let words = AskWords(request)
        guard SpokenEntry(request)?.isDefinite != true else { return false }
        return words.typedText == nil && !words.isStop && !words.isRefusal && !words.words.isEmpty
    }

    public static func requiresManualMenu(_ command: MenuCommandName) -> Bool {
        command.path.contains(where: KnownSteps.isGuarded)
    }

    public static func isHalting(_ request: String) -> Bool {
        let words = AskWords(request)
        return words.typedText == nil && SpokenEntry(request) == nil && words.isHalting
    }

    public static func staysWithPerson(_ text: String) -> Bool {
        KnownSteps.isGuarded(text)
    }

    public static func isNavigationCommand(_ text: String) -> Bool {
        canNameButton(text) && KnownSteps.isHarmless(text)
    }

    public static func requestsCalendarView(_ text: String) -> Bool {
        ControlCommand.interpret(AskWords(text))?.isCalendarView == true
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
        guard !onlyExact else { return .nothing }
        if words.typedText == nil, let entry = SpokenEntry(request),
           let finding = place(entry, words: words, in: reading) { return finding }
        guard !words.words.isEmpty, !words.isRefusal else {
            return .unclear
        }
        let allowed = words.isHalting ? usable.filter { !AskWords.begins($0.name) } : usable
        if let command = ControlCommand.interpret(words) {
            let matches = allowed.filter(command.matches)
            guard !matches.isEmpty else { return model == nil ? .nothing : .unclear }
            if command.needsChoice { return choices(matches, method: .exactName) }
            return settle(matches, words: words, method: .exactName, reading: reading)
        }
        if words.typedText == nil, let near = nearNames(words, among: allowed, reading: reading) { return near }
        let query = words.typedText == nil ? request : words.words.joined(separator: " ")
        return await ask(query, words: words, among: allowed, reading: reading)
    }

    public func finish(
        _ request: String,
        with control: ScreenControl,
        method: AskMethod,
        in reading: ScreenReading
    ) -> AskFinding {
        let words = AskWords(request)
        if words.typedText == nil, control.kind == .field, let text = SpokenEntry(request)?.text(for: control.name) {
            return propose(control, wish: .type(text), method: method, reading: reading)
        }
        return propose(control, wish: words.wish(for: control), method: method, reading: reading)
    }

    private func place(_ entry: SpokenEntry, words: AskWords, in reading: ScreenReading) -> AskFinding? {
        let fields = reading.controls.filter { $0.kind == .field }
        let fits = fields.compactMap { field in entry.text(for: field.name).map { (field, $0) } }
        if fits.count == 1, let (field, text) = fits.first, reading.isComplete {
            return propose(field, wish: .type(text), method: .exactName, reading: reading)
        }
        if !fits.isEmpty { return choices(fits.map(\.0), method: .exactName) }
        guard entry.isDefinite, !words.isStop else { return nil }
        return choices(fields, method: .exactName)
    }

    private func nearNames(
        _ words: AskWords, among controls: [ScreenControl], reading: ScreenReading
    ) -> AskFinding? {
        let own = controls.filter { !$0.isInWebPage && !$0.isMadeByPage }
        let slips = own.compactMap { control in words.slips(to: control.name).map { (control, $0) } }
        guard let fewest = slips.map(\.1).min() else { return nil }
        let near = slips.filter { $0.1 == fewest }.map(\.0)
        return fewest == 0 ? settle(near, words: words, method: .exactName, reading: reading)
            : choices(near, method: .exactName)
    }

    public static func canReviewNativeButton(_ control: ScreenControl, in reading: ScreenReading) -> Bool {
        control.kind == .button && !control.isMadeByPage && !control.isInWebPage
            && !reading.isQuestion && !reading.hasWebContent && reading.isComplete
            && reading.controls.contains(control) && !KnownSteps.isGuarded(control.name)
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
        if own.count > Self.mostNames {
            return await findInBatches(own, words: words, request: request, reading: reading, model: model)
        }
        let list = own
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

    private func findInBatches(
        _ controls: [ScreenControl], words: AskWords, request: String, reading: ScreenReading, model: any AskModel
    ) async -> AskFinding {
        let query = Set(words.words)
        var ranked: [(score: Int, item: ScreenControl)] = []
        for item in controls {
            let tokens = AskWords.split(AskWords.fold(item.name))
            ranked.append((tokens.count(where: { query.contains($0) }), item))
        }
        ranked.sort { $0.score > $1.score }
        let names = Dictionary(grouping: controls, by: Self.label)
        var seen: Set<String> = []
        let labels = ranked.map { Self.label($0.item) }.filter { seen.insert($0).inserted }
        for start in stride(from: 0, to: min(labels.count, Self.mostNames * 4), by: Self.mostNames) {
            let group = Array(labels[start...].prefix(Self.mostNames))
            do {
                let votes = try await answers(of: model, to: request, from: group, app: reading.app.name)
                let picked: [ScreenControl] = votes.compactMap(\.self).filter { group.contains($0) }
                    .flatMap { names[$0] ?? [] }
                if !picked.isEmpty { return choices(picked, method: .model) }
            } catch {
                return .modelRefused
            }
        }
        return .nothing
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
        return propose(control, wish: words.wish(for: control), method: method, reading: reading)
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
