import AskEngine
import Commander
import CoreProtocol
import Foundation

enum DesktopPlan {
    static let chooseWindow = "Choose a window"

    static func prepending(_ first: String, to request: String) -> String? {
        let suffix = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = suffix.isEmpty ? first : "\(first) then \(suffix)"
        guard let plan = try? make(text), plan.steps.first?.value == first else { return nil }
        return text
    }

    static func make(_ request: String) throws(AskPlan.Problem) -> AskPlan {
        try makeWithChords(request).plan
    }

    static func makeWithChords(_ request: String) throws(AskPlan.Problem) -> (plan: AskPlan, rawChords: Set<Int>) {
        guard request.utf8.count <= AskPlan.maximum * AskWireLimits.maxRequestBytes else { throw .tooLong }
        if let layout = try WindowPair(request) {
            return try (AskPlan(layout.steps.joined(separator: "; ")), [])
        }
        let corrected = try split(request)
        let original = try AskPlan(corrected)
        var steps: [String] = []
        var chords: Set<Int> = []
        for raw in original.steps {
            let expanded = expand(raw.value)
            if isRawChord(raw.value) {
                for offset in expanded.indices { chords.insert(steps.count + offset + 1) }
            }
            steps.append(contentsOf: expanded)
        }
        return try (AskPlan(steps.joined(separator: "; ")), chords)
    }

    static func isRawChord(_ step: String) -> Bool {
        let text = step.replacing(/^(?:(?:please|could you|would you|can you)[, ]+)+/.ignoresCase(), with: "")
            .replacing(/[.!?]$/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if shortcut(text) != nil { return true }
        return text
            .wholeMatch(of: /(?:press |hit )?(?:shift |ctrl |control |option |alt )?(?:cmd|command|⌘|⇧⌘|⌃|⌥)[+ ]?\S+/)
            != nil
    }

    static let pairs: [Character: Character] = [
        "“": "”", "„": "“", "«": "»", "「": "」", "『": "』", "\"": "\""
    ]

    private static var splitCorrectionMarker: Regex<Substring> {
        #/
            \x20*(?:actually|i\x20mean|i\x20meant|no,?\x20instead|wait,?\x20no
            |eigentlich|nein,?\x20eigentlich|ich\x20meine|nein,?\x20stattdessen|doch\x20nicht
            |en\x20realidad|no,?\x20mejor|quiero\x20decir|es\x20decir|mejor\x20dicho
            |en\x20fait|non,?\x20en\x20fait|je\x20veux\x20dire|non,?\x20plut[oô]t
            |in\x20realt[aà]|anzi|cio[eè]|no,?\x20meglio
            |na\x20verdade|quero\x20dizer|ali[aá]s|n[aã]o,?\x20melhor
            |точнее|нет,?\x20лучше|я\x20имел\x20в\x20виду|на\x20самом\x20деле
            |やっぱり|じゃなくて|ではなくて
            |아니야|사실은|말고
            |其实|其實|不对|不對)[,\x20、，]+
        /#
    }

    private static func split(_ request: String) throws(AskPlan.Problem) -> String {
        var text = ""
        var end: Character?
        var words = request[...]
        var beginning = true
        while !words.isEmpty {
            if beginning, let draft = try composition(words) {
                text += draft.steps
                words = draft.tail
            } else if beginning, let spoken = try dictation(words) {
                return text + spoken
            }
            beginning = false
            guard let character = words.popFirst() else { break }
            if let quote = end {
                if character == quote { end = nil }
            } else if let closing = pairs[character] {
                end = closing
            } else if character == ";" || character == "；" {
                beginning = true
            } else if character == "," || character == "、" || character == "，" || character.isWhitespace {
                if let marker = words.prefixMatch(of: Self.splitCorrectionMarker.ignoresCase()),
                   !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    words = words[marker.range.upperBound...]
                    text = ""
                    beginning = true
                    continue
                }
                if let marker = words.prefixMatch(of: /[ ]*(?:and +then|then|and) +/.ignoresCase()),
                   marker.output.lowercased().contains("then") || startsCommand(words[marker.range.upperBound...]) {
                    words = words[marker.range.upperBound...]
                    text += "; "
                    beginning = true
                    continue
                }
            }
            text.append(character)
        }
        return text
    }

    private static func composition(
        _ words: Substring
    ) throws(AskPlan.Problem) -> (steps: String, tail: Substring)? {
        let input = words.drop(while: \.isWhitespace)
        if let field = try spokenField(input) { return (field, "") }
        let verb = /(?:please )?(?:create|make|write|draft|compose) (?:an? )?(?:new )?(note|document|email|message) +/
        guard let match = input.prefixMatch(of: verb.ignoresCase()) else { return nil }
        var rest = words[match.range.upperBound...]
        let menu = switch match.1.lowercased() {
        case "note": "Menu New Note"
        case "document": "Menu New Document"
        default: "Menu New Message"
        }
        var steps = [menu]
        if menu == "Menu New Message" {
            if let to = rest.prefixMatch(of: /to +/.ignoresCase()) {
                rest = rest[to.range.upperBound...]
                try steps.append("Type “\(header(&rest, recipient: true))” into To")
            }
            if let subject = rest.prefixMatch(of: /(?:with )?(?:the )?subject[:,]? +/.ignoresCase()) {
                rest = rest[subject.range.upperBound...]
                try steps.append("Type “\(header(&rest, recipient: false))” into Subject")
            }
        }
        guard let intro = rest.prefixMatch(of: /(?:saying|that says|with the text)[:,]? +/.ignoresCase()) else {
            guard steps.count == 1 else { throw .invalid }
            return nil
        }
        let (body, tail) = try draftBody(rest[intro.range.upperBound...])
        steps.append("Type “\(body)”" + (steps.count > 1 ? " into Body" : ""))
        return (steps.joined(separator: "; "), tail)
    }

    private static func dictation(_ words: Substring) throws(AskPlan.Problem) -> String? {
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.prefixMatch(of: /dictate “/.ignoresCase()) == nil,
              let entry = SpokenEntry(said), entry.isDefinite,
              !entry.body.contains(where: { pairs[$0] != nil || $0 == "”" }) else { return nil }
        if let named = entry.named, !named.field.contains(/\b(?:then|and)\b|;/.ignoresCase()) {
            return "Type “\(named.text)” into \(named.field)"
        }
        return "Dictate “\(entry.body)”"
    }

    private static func spokenField(_ words: Substring) throws(AskPlan.Problem) -> String? {
        let command = /(?:(?:please|could you|would you|can you)[, ]+)*(?:fill|set) +(?:the +)?/
        let field = /([\p{L}\p{N}][\p{L}\p{M}\p{N} ’'.\/_-]{0,79}?) +field +(?:with|to) +/
        guard let prefix = words.prefixMatch(of: command.ignoresCase()),
              let name = words[prefix.range.upperBound...].prefixMatch(of: field.ignoresCase()),
              !name.1.contains(/\b(?:then|actually|and set|and fill)\b/.ignoresCase()) else { return nil }
        let content = words[name.range.upperBound...]
        if let first = content.first, pairs[first] != nil { return nil }
        let (body, _) = try draftBody(content)
        return "Type “\(body)” into \(name.1)"
    }

    private static func draftBody(_ content: Substring) throws(AskPlan.Problem) -> (Substring, Substring) {
        let body: Substring
        let tail: Substring
        if let first = content.first, let closing = pairs[first] {
            guard let end = content.dropFirst().firstIndex(of: closing) else { throw .invalid }
            body = content.dropFirst()[..<end]
            tail = content[content.index(after: end)...]
            guard tail.allSatisfy(\.isWhitespace) ||
                tail.prefixMatch(of: /\s*(?:[;；]|,? *(?:and then|then|and) +)/.ignoresCase()) != nil
            else { throw .invalid }
        } else {
            body = content
            tail = ""
        }
        guard !body.allSatisfy(\.isWhitespace), !body.contains("”") else { throw .invalid }
        return (body, tail)
    }

    private static func header(_ rest: inout Substring, recipient: Bool) throws(AskPlan.Problem) -> Substring {
        let value: Substring
        if let first = rest.first, let closing = pairs[first] {
            guard let end = rest.dropFirst().firstIndex(of: closing) else { throw .invalid }
            value = rest.dropFirst()[..<end]
            rest = rest[rest.index(after: end)...]
        } else {
            let stop = /[ ]+(?:saying|that says|with the text)[:,]? +/
            let next = /[ ]+(?:(?:with )?(?:the )?subject|saying|that says|with the text)[:,]? +/
            guard let marker = rest.firstMatch(of: (recipient ? next : stop).ignoresCase()) else { throw .invalid }
            value = rest[..<marker.range.lowerBound]
            guard !value.contains(/[;；"“”]/), !value.contains(/\b(?:then|actually)\b/.ignoresCase()) else {
                throw .invalid
            }
            rest = rest[marker.range.lowerBound...]
        }
        guard !value.allSatisfy(\.isWhitespace), !value.contains("”"),
              let space = rest.prefixMatch(of: /,? +/) else { throw .invalid }
        rest = rest[space.range.upperBound...]
        return value
    }

    static func asksForField(_ text: String) -> Bool {
        guard let verb = text.prefixMatch(of: /(?:type|write|enter) +/.ignoresCase()) else { return false }
        let body = text[verb.range.upperBound...]
        guard let first = body.first, let end = pairs[first], body.last == end else { return false }
        return body.count > 2 && !body.dropFirst().dropLast().contains(end)
    }

    private static func startsCommand(_ tail: Substring) -> Bool {
        let verbs = [
            "open",
            "launch",
            "switch to",
            "find",
            "type",
            "enter",
            "put",
            "fill",
            "set",
            "read",
            "focus",
            "review",
            "click",
            "press",
            "show",
            "scroll",
            "turn",
            "go to",
            "search",
            "add",
            "choose",
            "create",
            "make",
            "write",
            "draft",
            "compose",
            "move",
            "visit",
            "select"
        ]
        let beginning = tail.prefix(12).lowercased()
        return verbs.contains { beginning.hasPrefix($0 + " ") }
    }

    private static func expand(_ original: String) -> [String] {
        let text = original.replacing(/^(?:(?:please|could you|would you|can you)[, ]+)+/.ignoresCase(), with: "")
        let searchSite = /search (?:the web |online )?for (.+) (?:on|using) (.+)/
        let choice = DesktopSite.selection(text)
        if let site = (choice?.command ?? text).wholeMatch(of: searchSite.ignoresCase()),
           let url = SearchSite.destination(String(site.2), query: String(site.1)) {
            let browser = choice.map { " in " + $0.name } ?? ""
            return ["Visit \(url.absoluteString)" + browser]
        }
        if let field = NamedField(text) { return [field.command] }
        let command = text.replacing(/[.!?]$/, with: "")
        if let search = command.wholeMatch(
            of: /(?:find|search for) (["“][^"”]+["”])(?: in (?:this |the )?(?:page|document|window))?/.ignoresCase()
        ) {
            return ["Find", "Type \(search.1) into Find"]
        }
        if let task = CalculatorTask.parse(command) { return task }
        if let shortcut = shortcut(command.lowercased()) { return [shortcut] }
        if let alias = aliases[command.lowercased()] { return [alias] }
        if let nav = NavigationCommand(command) {
            return switch nav {
            case .menu: [command]
            case let .press(name): [name]
            }
        }
        return [text]
    }

    private static func shortcut(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: /(?:press |hit )?(?:cmd|command|⌘)[+ ]?(.+)/) else { return nil }
        let key = String(match.1)
        return [
            "f": "Find", "g": "Find Next", "t": "New Tab", "n": "New Window",
            "z": "Menu Undo", "r": "Menu Reload Page", "w": "Menu Close Window",
            "+": "Menu Zoom In", "=": "Menu Zoom In", "plus": "Menu Zoom In",
            "-": "Menu Zoom Out", "minus": "Menu Zoom Out", "0": "Menu Actual Size",
            "[": "Menu Back", "]": "Menu Forward", "shift g": "Menu Find Previous"
        ][key]
    }

    private static let aliases = [
        "show me the next match": "Find Next", "next match": "Find Next", "previous match": "Find Previous",
        "press shift command g": "Menu Find Previous", "press ⇧⌘g": "Menu Find Previous",
        "open a new tab": "New Tab", "open a new window": "New Window", "go back": "Back",
        "reload": "Menu Reload Page", "refresh this page": "Menu Reload Page", "close tab": "Menu Close Tab",
        "next tab": "Menu Show Next Tab", "previous tab": "Menu Show Previous Tab"
    ]
}

struct WindowPair: Equatable {
    let request: String
    let left: String
    let right: String
    let display: Int

    init?(_ request: String) throws(AskPlan.Problem) {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = /^(?:please +)?(open|launch|tile|arrange) +/
        let suffix = /[ ]+side by side(?: +on +(?:display|screen) +(\S+?))?[.!]?$/
        guard let action = text.prefixMatch(of: prefix.ignoresCase()),
              let end = text.firstMatch(of: suffix.ignoresCase()),
              !text.contains(/[;；"”“«»「」『』]/), !text.contains(/\b(?:then|actually)\b/.ignoresCase()) else {
            return nil
        }
        guard action.range.upperBound < end.range.lowerBound else { throw .invalid }
        let names = text[action.range.upperBound ..< end.range.lowerBound]
        let pair = /([\p{L}\p{N}][\p{L}\p{N} .’'+_-]{0,95}?) +and +([\p{L}\p{N}][\p{L}\p{N} .’'+_-]{0,95})/
        guard let match = names.wholeMatch(of: pair.ignoresCase()),
              !match.2.contains(/\band\b/.ignoresCase()),
              String(match.1).caseInsensitiveCompare(String(match.2)) != .orderedSame,
              let number = Int(end.1 ?? "1"), number > 0 else { throw .invalid }
        self.request = request
        let launch = ["open", "launch"].contains(action.1.lowercased())
        let verb = launch ? "Launch" : "Switch to"
        left = "\(verb) “\(match.1)”"
        right = "\(verb) “\(match.2)”"
        display = number
    }

    var steps: [String] {
        [left, "Tile window left on display \(display)", right, "Tile window right on display \(display)"]
    }
}

struct SuggestedRoute: Equatable, Sendable {
    let title: String
    let steps: [String]

    static func propose(
        goal: String, in reading: ScreenReading, apps: AppNames = .none, model: any AskModel
    ) async -> Self? {
        guard model.state == .ready, !reading.isQuestion, reading.isComplete, AskFinder.canNameButton(goal),
              !goal.contains("?"), !goal.contains("\""), !goal.contains("“") else { return nil }
        let requiredApps = Set(
            apps.mentioned(in: goal).filter {
                $0.caseInsensitiveCompare(reading.app.name) != .orderedSame
            }
        )
        let routes = options(in: reading)
        let names = routes.map(\.title)
        guard !Task.isCancelled else { return nil }
        let first = try? await model.select(.plan, from: names, for: goal, in: reading.app.name)
        guard !Task.isCancelled else { return nil }
        let second = try? await model.select(.plan, from: names.reversed(), for: goal, in: reading.app.name)
        let validated = BoundedPlannerSelection.validate(
            backendReady: model.state == .ready,
            firstPass: first,
            reversedPass: second,
            allowedOptions: names,
            requiredApps: requiredApps,
            stepsForOption: { title in routes.first(where: { $0.title == title })?.steps ?? [] },
            apps: apps
        )
        guard case let .accepted(chosen) = validated else { return nil }
        return routes.first { $0.title == chosen }
    }

    static func options(in reading: ScreenReading) -> [Self] {
        var routes = navigation(in: reading)
        routes += [
            Self(title: "Read visible text in this window", steps: ["Read this window"]),
            Self(title: "Scroll down", steps: ["Scroll down"]),
            Self(title: "Scroll up", steps: ["Scroll up"]),
            Self(title: "Place the window on the left", steps: ["Tile window left"]),
            Self(title: "Place the window on the right", steps: ["Tile window right"]),
            Self(title: "Center the window", steps: ["Center window"])
        ]
        if reading.hasWebContent {
            routes += [
                Self(title: "Go to the next open tab", steps: ["Menu Show Next Tab"]),
                Self(title: "Go to the previous open tab", steps: ["Menu Show Previous Tab"]),
                Self(title: "Refresh the page", steps: ["Menu Reload Page"])
            ]
        }
        routes += [
            Self(title: "Open a new window and put it on the left", steps: ["New Window", "Tile window left"]),
            Self(title: "Open a new window and put it on the right", steps: ["New Window", "Tile window right"]),
            Self(title: "Scroll down and read the next section", steps: ["Scroll down", "Read this window"]),
            Self(title: "Make the window fill the screen", steps: ["Fill window"]),
            Self(title: "Find the next occurrence", steps: ["Find Next"])
        ]
        return routes
    }

    static func navigationNames(in reading: ScreenReading) -> [String] {
        navigation(in: reading).map(\.title)
    }

    private static func navigation(in reading: ScreenReading) -> [Self] {
        guard reading.isComplete, !reading.isQuestion else { return [] }
        func key(_ control: ScreenControl) -> String {
            control.name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        }
        let groups = Dictionary(grouping: reading.controls, by: key)
        var routes: [Self] = []
        for item in reading.controls where routes.count < 16 {
            let name = item.name
            guard groups[key(item)]?.count == 1, item.kind == .button || item.kind == .tab,
                  !item.isInWebPage, !item.isMadeByPage, name.utf8.count <= 96,
                  name.wholeMatch(of: /[\p{L}\p{N}\p{M} ’'-]+/) != nil,
                  AskFinder.isNavigationCommand(name), !AskFinder.needsFinger(item, in: reading),
                  (try? DesktopPlan.make(name).steps.map(\.value)) == [name] else { continue }
            routes.append(Self(title: name, steps: [name]))
        }
        return routes
    }
}
