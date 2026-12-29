public struct Interpreter: Sendable {
    public enum Reading: Equatable, Sendable {
        case words([String], skill: SkillRun?)
        case restore
        case unclear(FollowUp.Question)
    }

    public let apps: AppNames
    public let skills: SkillBook

    public init(apps: AppNames, skills: SkillBook = SkillBook([])) {
        self.apps = apps
        self.skills = skills
    }

    public func read(
        _ said: String,
        after subject: Conversation.Subject,
        front: FrontPlace,
        pending: CapabilityCall? = nil,
        split: (String) -> [String]?
    ) -> Reading {
        let plain = FollowUp.withoutOpening(said)
        let requests = [plain, FollowUp.withoutThanks(plain)] + [FollowUp.correction(in: plain)].compactMap(\.self)
        for request in requests {
            if let run = skills.run(for: request, front: front) { return .words(run.calls.map(\.words), skill: run) }
        }
        let steps = FollowUp.usesLastField(plain) ? [plain] : split(plain) ?? [plain]
        var known = subject
        var app = front.name
        var words: [String] = []
        for (index, rawStep) in steps.enumerated() {
            let step = FollowUp.selfCorrected(rawStep)
            let follow = FollowUp(known, front: app, apps: apps, pending: index == 0 ? pending : nil)
            let meaning = follow.meaning(of: step)
            known.follow(to: app)
            switch meaning {
            case .restore where steps.count == 1: return .restore
            case .restore: return .unclear(.nothingToRepeat)
            case let .unclear(question): return .unclear(question)
            case let .calls(calls):
                for call in calls { advance(&known, &app, with: call, isFirst: index == 0) }
                words += calls.map(\.words)
            case let .asSaid(text):
                let call = CapabilityCall(text, apps: apps)
                if let call { advance(&known, &app, with: call, isFirst: index == 0) }
                words.append(canonical(text, call))
            }
        }
        return .words(words, skill: nil)
    }

    private func advance(
        _ subject: inout Conversation.Subject, _ app: inout String, with call: CapabilityCall, isFirst: Bool
    ) {
        subject.last = isFirst ? [call] : subject.last + [call]
        subject.note(call)
        if case let .openApp(name) = call { app = name }
    }

    private func canonical(_ said: String, _ call: CapabilityCall?) -> String {
        let end = said.lastIndex { $0 != "." && $0 != "!" }
        let text = end.map { said[$0].isLetter || said[$0].isNumber ? String(said[...$0]) : said } ?? said
        switch call {
        case .scroll, .place: return call?.words ?? text
        case let .openApp(name):
            guard let match = text.wholeMatch(of: /(open|launch|switch to|bring forward) (.+)/.ignoresCase()),
                  match.2.folded().trimmingCharacters(in: FollowUp.edges.union(["“", "”", "\""])) != name.folded()
            else { return text }
            return "\(match.1) “\(name)”"
        default: return text
        }
    }
}

public struct FrontPlace: Equatable, Sendable {
    public let name: String
    public let bundleID: String

    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }
}

extension Substring {
    func folded() -> String {
        String(self).folded()
    }
}
