import AskEngine
import Foundation

public struct FollowUp: Sendable {
    public enum Meaning: Equatable, Sendable {
        case asSaid(String)
        case calls([CapabilityCall])
        case restore
        case unclear(Question)
    }

    public enum Question: Equatable, Sendable {
        case whichApp, whichControl, whichField, whichSide, nothingToRepeat, textIsIn, whatInstead, sayAllKeys

        public var text: String {
            switch self {
            case .whichApp: "Which app do you mean? Say its name."
            case .whichControl: "Which control do you mean? Say its name."
            case .whichField: "Which field do you mean? Say its name."
            case .whichSide: "Left or right?"
            case .nothingToRepeat: "There is nothing to repeat yet."
            case .sayAllKeys: "Say the whole calculation again, so that it starts from a clear display."
            case .whatInstead: "What should Vetro do instead?"
            case .textIsIn: "That text is already in the field. Say “undo that” first."
            }
        }
    }

    let subject: Conversation.Subject
    let front: String
    let apps: AppNames
    let pending: CapabilityCall?

    public init(
        _ subject: Conversation.Subject, front: String, apps: AppNames, pending: CapabilityCall? = nil
    ) {
        self.subject = subject
        self.front = front
        self.apps = apps
        self.pending = pending
    }

    private static var fieldReference: Regex<(Substring, Substring)> {
        /(?:type|write|enter|add|put) (.+?) (?:in|into) (?:it|there|that field|the same field)[.!]?/
    }

    static func usesLastField(_ text: String) -> Bool {
        !text.contains(/["“”„«»「」『』;；]/) && text.wholeMatch(of: fieldReference.ignoresCase()) != nil
    }

    public func meaning(of said: String) -> Meaning {
        let text = Self.withoutThanks(Self.withoutOpening(said))
        if let known = knownField(text) { return known }
        if SpokenEntry(text)?.isDefinite == true { return .asSaid(text) }
        if let correction = Self.correction(in: text) {
            return replace(with: correction)
        }
        let words = text.folded().trimmingCharacters(in: Self.edges)
        return repetition(words) ?? undoing(words) ?? placement(words) ?? returning(words) ?? pointing(words)
            ?? .asSaid(text)
    }

    private static let verbs = Set("""
    open launch switch show click press tap choose select put move tile center centre fill scroll type write enter
    read find search turn go visit create make close menu where what which who how summarize rename undo redo zoom
    maximize bring focus look note take check reload refresh minimize minimise dictate say insert
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static let edges = CharacterSet(charactersIn: " .!?,")

    private static var openingPrefix: Regex<(Substring, Substring)> {
        /^(?:okay|ok|alright|great|thanks|thank you|and then|and|then|also|now|so)(,?)[ ]+/
    }

    private static var politePrefix: Regex<Substring> {
        /^(?:(?:please|could you|can you|would you|i want to|i['’]d like to)[, ]+)+/
    }

    public static func withoutOpening(_ said: String) -> String {
        let whole = said.trimmingWhitespace()
        var text = whole
        while true {
            var changed = false
            if let match = text.prefixMatch(of: Self.openingPrefix.ignoresCase()) {
                let rest = String(text[match.range.upperBound...])
                if !match.1.isEmpty || continues(rest) {
                    text = rest
                    changed = true
                }
            }
            let unpolite = text.replacing(Self.politePrefix.ignoresCase(), with: "")
            if unpolite != text {
                text = unpolite
                changed = true
            }
            if !changed { break }
        }
        return text.isEmpty ? whole : text
    }

    static func withoutThanks(_ text: String) -> String {
        guard SpokenEntry(text) == nil else { return text }
        let request = text.replacing(/,?[ ]+(?:please|thanks|thank you)[.!]?$/.ignoresCase(), with: "")
        return request.isEmpty ? text : request
    }

    private static func continues(_ rest: String) -> Bool {
        let afterPolite = rest.replacing(Self.politePrefix.ignoresCase(), with: "")
        if afterPolite != rest { return continues(afterPolite) }
        if let match = rest.prefixMatch(of: Self.openingPrefix.ignoresCase()) {
            let tail = String(rest[match.range.upperBound...])
            if !tail.isEmpty { return continues(tail) }
        }
        if SpokenEntry(rest)?.isDefinite == true { return true }
        let first = rest.folded().split { !$0.isLetter }.first.map(String.init) ?? ""
        let words = ["again", "more", "the", "same", "do", "it", "that", "now", "then", "please", "could", "can", "no"]
        return startsWithVerb(rest) || words.contains(first)
    }

    public static func selfCorrected(_ text: String) -> String {
        let dictatedContent = /\b(?:saying|that says|with the text|field (?:with|to))\b/
        guard SpokenEntry(text)?.isDefinite != true,
              !text.contains(dictatedContent.ignoresCase()),
              !text.contains(where: { ["\"", "“", "”", "„", "«", "»", "「", "」", "『", "』"].contains($0) })
        else { return text }
        let markers: [Regex<(Substring, Substring)>] = [
            /^.+?[, ]+(?:actually|i mean|i meant|no,? instead|wait,? no)[, ]+(.+)$/,
            /^.+?[, ]+(?:eigentlich|nein,? eigentlich|ich meine|nein,? stattdessen|doch nicht)[, ]+(.+)$/,
            /^.+?[, ]+(?:en realidad|no,? mejor|quiero decir|es decir|mejor dicho)[, ]+(.+)$/,
            /^.+?[, ]+(?:en fait|non,? en fait|je veux dire|non,? plut[oô]t)[, ]+(.+)$/,
            /^.+?[, ]+(?:in realt[aà]|anzi|cio[eè]|no,? meglio)[, ]+(.+)$/,
            /^.+?[, ]+(?:na verdade|quero dizer|ali[aá]s|n[aã]o,? melhor)[, ]+(.+)$/,
            /^.+?[, ]+(?:точнее|нет,? лучше|я имел в виду|на самом деле)[, ]+(.+)$/,
            /^.+?[、, ]*(?:やっぱり|じゃなくて|ではなくて)[、, ]*(.+)$/,
            /^.+?[、, ]*(?:아니야|사실은|말고)[, ]+(.+)$/,
            /^.+?[，, ]*(?:其实|其實|不对|不對|不是)[，, ]*(.+)$/
        ]
        var current = text.trimmingWhitespace()
        while true {
            var replaced: String?
            for marker in markers {
                if let match = current.wholeMatch(of: marker.ignoresCase()) {
                    let tail = String(match.1).trimmingWhitespace()
                    if !tail.isEmpty { replaced = tail
                        break
                    }
                }
            }
            guard let next = replaced, next != current else { return current }
            current = next
        }
    }

    public static func correction(in text: String) -> String? {
        let start =
            /^(?:(?:no|nope|wait(?! for| until| a)|sorry|oops|actually)[, ]+)+(?:i (?:meant|mean|said)[, ]+)?(.+)$/
        let meant = /^i (?:meant|mean|said)[, ]+(.+)$/
        let not = /^not (?:.+?), (?:but )?(.+)$/
        let instead = /^(.+?),? instead[.!]?$/
        let localized: [Regex<(Substring, Substring)>] = [
            /^(?:(?:nein|eigentlich|entschuldigung)[, ]+)+(?:ich meine[, ]+)?(.+)$/,
            /^(?:(?:no|en realidad|perd[oó]n)[, ]+)+(?:quiero decir[, ]+)?(.+)$/,
            /^(?:(?:non|en fait|pardon|d[eé]sol[eé])[ ,]+)+(?:je veux dire[, ]+)?(.+)$/,
            /^(?:(?:no|in realt[aà]|anzi|scusa)[, ]+)+(.+)$/,
            /^(?:(?:n[aã]o|na verdade|desculpa|ali[aá]s)[, ]+)+(?:quero dizer[, ]+)?(.+)$/,
            /^(?:(?:нет|точнее|на самом деле|извини)[, ]+)+(.+)$/,
            /^(?:やっぱり|いや|ごめん)[、, ]*(.+)$/,
            /^(?:아니|아니야|사실은|미안)[, ]+(.+)$/,
            /^(?:其实|其實|不对|不對|抱歉)[，, ]*(.+)$/
        ]
        for pattern in [start, meant, not] + localized {
            if let match = text.wholeMatch(of: pattern.ignoresCase()) {
                let rest = String(match.1)
                return rest.wholeMatch(of: instead.ignoresCase()).map { String($0.1) } ?? rest
            }
        }
        if let match = text.wholeMatch(of: instead.ignoresCase()) { return String(match.1) }
        return nil
    }

    private func replace(with said: String) -> Meaning {
        let complaint = /(?:that['’]?s|that is|it['’]?s|it is|this is|not|wrong|don['’]t|do not)(?:[ ].*)?/
        if said.folded().trimmingCharacters(in: Self.edges).wholeMatch(of: complaint) != nil {
            return .unclear(.whatInstead)
        }
        let calls = pending.map { [$0] } ?? subject.last
        guard let last = calls.last else { return .asSaid(said) }
        if Self.isOtherSide(said) {
            guard case let .place(spot) = last, let other = spot.opposite else { return .unclear(.whichSide) }
            return onSubject(.place(other))
        }
        if case .place = last, let spot = WindowSpot(place: said) { return onSubject(.place(spot)) }
        if case .openApp = last, let spot = WindowSpot(place: said) { return onSubject(.place(spot)) }
        if CapabilityCall(said, apps: apps) != nil || Self.startsWithVerb(said) { return .asSaid(said) }
        return replace(last, with: said)
    }

    private func replace(_ last: CapabilityCall, with said: String) -> Meaning {
        let name = said.trimmingCharacters(in: Self.edges)
            .replacing(/^(?:the|on|in|to)[ ]/.ignoresCase(), with: "")
        let app = apps.match(name)
        switch last {
        case .openApp: return .calls([.openApp(app ?? name)])
        case let .scroll(down, amount):
            return ["up", "down"].contains(name.folded())
                ? .calls([.scroll(down: name.folded() == "down", amount: amount)])
                : .calls([.scroll(down: !down, amount: amount)])
        case .press, .locate, .menu: return .calls([Self.renamed(last, to: name)])
        case let .turn(control, _):
            if ["on", "off"].contains(name.folded()) { return onSubject(.turn(control, on: name.folded() == "on")) }
            return .calls([Self.renamed(last, to: name)])
        case let .type(_, field):
            return pending == nil ? .unclear(.textIsIn) : .calls([.type(said.trimmingWhitespace(), field: field)])
        case .place: return app.map { .calls([.openApp($0), last]) } ?? .unclear(.whichSide)
        case .focusWindow: return .calls([.focusWindow(name)])
        case .read, .visit: return .asSaid(said)
        }
    }

    private static func renamed(_ call: CapabilityCall, to name: String) -> CapabilityCall {
        switch call {
        case .press: .press(name)
        case .locate: .locate(name)
        case .menu: .menu(name)
        case let .turn(_, on): .turn(name, on: on)
        default: call
        }
    }

    private static func isOtherSide(_ said: String) -> Bool {
        let text = said.folded().trimmingCharacters(in: edges)
        return text.wholeMatch(of: /(?:on |to )?(?:the )?(?:other|opposite) (?:side|half|way)/) != nil
    }

    public static func startsWithVerb(_ said: String) -> Bool {
        verbs.contains(said.folded().split { !$0.isLetter }.first.map(String.init) ?? "")
    }

    public static func isSessionUndo(_ said: String) -> Bool {
        let corrected = selfCorrected(said)
        let candidate = correction(in: corrected) ?? corrected
        let text = withoutThanks(withoutOpening(candidate))
        let words = text.folded().trimmingCharacters(in: edges)
        let undo = /(?:undo (?:it|that)|take (?:it|that) back|put (?:it|that) back(?: where it was)?)/
        return words.wholeMatch(of: undo) != nil
    }
}

private extension FollowUp {
    var isElsewhere: Bool { subject.app.map { $0 != front } ?? false }

    var hasSingleKeys: Bool {
        subject.last.contains { if case let .press(name) = $0 { name.count == 1 } else { false } }
    }

    func repetition(_ words: String) -> Meaning? {
        let again = /(?:again|(?:do|say) (?:it|that) again|once more|one more time|repeat(?: that)?|same again)/
        let more = /(?:(?:a (?:bit|little) )?(?:more|further)|keep (?:going|scrolling))/
        if words.wholeMatch(of: again) != nil {
            if hasSingleKeys { return .unclear(.sayAllKeys) }
            if isElsewhere, subject.last.first?.isBoundToApp == true { return .unclear(.whichApp) }
            return subject.last.isEmpty ? .unclear(.nothingToRepeat) : .calls(subject.last)
        }
        if words.wholeMatch(of: more) != nil {
            guard case let .scroll(down, amount) = subject.last.last else { return nil }
            let step: ScrollAmount = amount == .edge ? .normal : amount
            return .calls([.scroll(down: down, amount: step)])
        }
        let same = /(?:do )?(?:the )?same (?:thing )?(?:for|in|with|to|on) (.+)/
        let about = /(?:what|how) about (.+)/
        guard let match = words.wholeMatch(of: same) ?? words.wholeMatch(of: about) else { return nil }
        let rest = String(match.1).trimmingCharacters(in: Self.edges)
        guard let app = apps.match(rest) else {
            return subject.last.isEmpty ? nil : replace(with: rest)
        }
        if hasSingleKeys { return .unclear(.sayAllKeys) }
        let others = subject.last.filter { $0.capability != .openApp && $0.capability != .typeText }
        return .calls([.openApp(app)] + others)
    }

    func undoing(_ words: String) -> Meaning? {
        let undo = /(?:undo(?: (?:it|that))?|take (?:it|that) back|put (?:it|that) back(?: where it was)?)/
        guard words.wholeMatch(of: undo) != nil else { return nil }
        let isPlain = words == "undo"
        switch subject.last.last {
        case .openApp where isPlain, .scroll where isPlain, .turn where isPlain: return nil
        case .place: return .restore
        case .openApp: return subject.earlierApp.map { .calls([.openApp($0)]) } ?? .unclear(.whichApp)
        case let .scroll(down, amount): return .calls([.scroll(down: !down, amount: amount)])
        case let .turn(name, on): return onSubject(.turn(name, on: !on))
        case .press, .type, .menu: return onSubject(.menu("Undo"))
        case .focusWindow, .read, .locate, .visit, nil: return nil
        }
    }

    func placement(_ words: String) -> Meaning? {
        let put = /(?:put|move|tile|snap|place|make) (it|that one|(?:that|the) (?:window|app)|that|this(?: one)?) (.+)/
        let whole = /(center|centre|fill|maximi[sz]e) (?:it|that|that one|(?:that|the) (?:window|app))/
        if let match = words.wholeMatch(of: whole) {
            return onSubject(.place(WindowSpot(match.1.hasPrefix("cent") ? .center : .fill)))
        }
        let appPlace =
            /(?:put|move|tile|snap|place|open|launch|show|bring up) (.+?) ((?:on|to|in|at|over)[ ].+|full ?screen)/
        if let match = words.wholeMatch(of: appPlace),
           let app = apps.match(String(match.1)), let spot = WindowSpot(place: String(match.2)) {
            return .calls((app == front ? [] : [.openApp(app)]) + [.place(spot)])
        }
        guard let match = words.wholeMatch(of: put) else { return nil }
        if Self.isOtherSide(String(match.2)) {
            guard case let .place(spot) = subject.last.last, let other = spot.opposite else {
                return .unclear(.whichSide)
            }
            return onSubject(.place(other))
        }
        if ["bigger", "larger"].contains(match.2) { return onSubject(.place(WindowSpot(.fill))) }
        let isFront = match.1.hasPrefix("this")
        return WindowSpot(place: String(match.2)).map { isFront ? .calls([.place($0)]) : onSubject(.place($0)) }
    }

    func returning(_ words: String) -> Meaning? {
        let back = /(?:switch|go|jump|flip) back(?: to (.+))?/
        let other = /(?:it|that|that app|the (?:last|previous|other) (?:app|one|window))/
        if words != "go back", let match = words.wholeMatch(of: back) {
            if let name = match.1, name.wholeMatch(of: other) == nil {
                return apps.match(String(name)).map { .calls([.openApp($0)]) }
            }
            return subject.earlierApp.map { .calls([.openApp($0)]) } ?? .unclear(.whichApp)
        }
        let show = /(?:open|show|focus|switch to|go to|bring (?:up|back|forward)) (?:me )?(.+?)(?: again)?/
        guard let match = words.wholeMatch(of: show) else { return nil }
        if match.1.wholeMatch(of: /that (?:app|window)|it|that/) != nil {
            return subject.app.map { .calls([.openApp($0)]) } ?? .unclear(.whichApp)
        }
        return match.1.wholeMatch(of: other) == nil ? nil
            : subject.earlierApp.map { .calls([.openApp($0)]) } ?? .unclear(.whichApp)
    }

    func knownField(_ text: String) -> Meaning? {
        guard let match = text.wholeMatch(of: Self.fieldReference.ignoresCase()) else { return nil }
        let value = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        guard !value.isEmpty else { return nil }
        guard !isElsewhere else { return .unclear(.whichField) }
        return subject.field.map { .calls([.type(value, field: $0)]) } ?? .unclear(.whichField)
    }

    func pointing(_ words: String) -> Meaning? {
        if words.wholeMatch(of: /(?:click|press|choose|select|tap|hit) (?:it|that|that one|that button)/) != nil {
            return subject.control.map { onSubject(.press($0)) } ?? .unclear(.whichControl)
        }
        let turn = /(?:turn|switch) (?:(?:it|that) (?:back )?(on|off)|(on|off) (?:it|that))/
        if let match = words.wholeMatch(of: turn), let state = match.1 ?? match.2 {
            return subject.toggle.map { onSubject(.turn($0.name, on: state == "on")) } ?? .unclear(.whichControl)
        }
        if words.wholeMatch(of: /close (?:it|that|this|(?:that|this|the) window)/) != nil {
            return onSubject(.menu("Close Window"))
        }
        if words.wholeMatch(of: /read (?:it|that|this)(?: out)?(?: (?:loud|aloud))?(?: to me)?/) != nil {
            return onSubject(.read("Read this window"))
        }
        return nil
    }

    func onSubject(_ call: CapabilityCall) -> Meaning {
        guard let app = subject.app, isElsewhere else { return .calls([call]) }
        return .calls([.openApp(app), call])
    }
}
