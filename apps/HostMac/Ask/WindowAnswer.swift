import AskEngine
import CoreProtocol
import Foundation

struct WindowAnswer: Equatable {
    let evidence: [ScreenControl]
    let summary: String?
    let unknownStates: Int

    static func recognizes(_ text: String) -> Bool {
        if case .filter = ControlQuestion(text) { return false }
        return text.contains("?") || text.contains(" ")
    }

    init(
        _ question: String,
        controls: [ScreenControl],
        kind: AskTargetKind?,
        partial: Bool,
        location: (ScreenControl) -> String? = { _ in nil }
    ) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = kind.map { wanted in controls.filter { $0.kind == wanted } } ?? controls
        guard !text.isEmpty else {
            evidence = all
            summary = nil
            unknownStates = 0
            return
        }
        guard text.utf8.count <= AskWireLimits.maxRequestBytes else {
            evidence = []
            summary = "Use a shorter question."
            unknownStates = 0
            return
        }

        let query = ControlQuestion(text)
        let matches = all.filter(query.matches)
        evidence = matches
        unknownStates = query.checksSwitches ? all.count { $0.kind == .onOffSwitch && $0.isOn == nil } : 0
        if matches.isEmpty {
            summary = "No matching controls in the last check."
        } else if case let .switches(enabled) = query {
            let names = matches.prefix(4).map(\.name).formatted(.list(type: .and))
            let verb = matches.count == 1 ? "was" : "were"
            let extra = matches.count > 4 ? " Plus \(matches.count - 4) more." : ""
            summary = "\(names) \(verb) \(enabled ? "on" : "off")." + extra
        } else if case .named = query, matches.count == 1, let control = matches.first {
            if control.kind == .onOffSwitch {
                summary = control.isOn.map { "\(control.name) was \($0 ? "on" : "off")." }
                    ?? "Vetro couldn’t read the state of \(control.name)."
            } else if let place = location(control) {
                summary = "Found \(control.name) \(place)."
            } else {
                summary = "Found \(control.name). Select it to see where it is."
            }
        } else {
            let noun = matches.count == 1 ? "control" : "controls"
            let count = partial ? "At least \(matches.count)" : "\(matches.count)"
            summary = "\(count) matching \(noun) at the last check."
        }
    }
}

private enum ControlQuestion {
    case role(AskTargetKind?)
    case switches(Bool)
    case named(String, AskTargetKind?)
    case filter(String)

    init(_ input: String) {
        let text = input.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
        switch text {
        case "which switches are on", "switches on", "what is on": self = .switches(true)
        case "which switches are off", "switches off", "what is off": self = .switches(false)
        case "what can i do here", "what's here", "what is here": self = .role(nil)
        default: self = Self.subject(text) ?? .filter(input)
        }
    }

    private static func subject(_ text: String) -> Self? {
        let groups: [String: AskTargetKind] = [
            "buttons": .button, "links": .link, "tabs": .tab, "menus": .menu,
            "switches": .onOffSwitch, "text fields": .field, "fields": .field
        ]
        for start in ["how many ", "show me ", "list ", "show ", ""] where text.hasPrefix(start) {
            let noun = String(text.dropFirst(start.count))
            if noun == "controls" { return .role(nil) }
            if let kind = groups[noun] { return .role(kind) }
        }
        if ["find next", "find previous", "find and replace", "find again"].contains(text)
            || text.hasPrefix("find in ") { return nil }
        for start in ["where is ", "where’s ", "where's ", "is there ", "show me ", "is ", "find ", "locate "]
            where text.hasPrefix(start) {
            var name = String(text.dropFirst(start.count))
            if start == "is " {
                for ending in [" on", " off", " visible"] where name.hasSuffix(ending) {
                    name.removeLast(ending.count)
                    break
                }
            }
            if let article = ["the ", "an ", "a "].first(where: name.hasPrefix) { name.removeFirst(article.count) }
            return namedControl(name)
        }
        return nil
    }

    private static func namedControl(_ input: String) -> Self? {
        let roles: [(String, AskTargetKind)] = [
            (" text field", .field), (" field", .field), (" button", .button), (" tab", .tab),
            (" switch", .onOffSwitch), (" link", .link), (" menu", .menu)
        ]
        let role = roles.first { input.hasSuffix($0.0) }
        let text = input.dropLast(role?.0.count ?? 0)
        let literal = text.trimmingCharacters(in: CharacterSet(charactersIn: " “”\""))
        return literal.isEmpty ? nil : .named(literal, role?.1)
    }

    var checksSwitches: Bool {
        if case .switches = self { return true }
        return false
    }

    func matches(_ control: ScreenControl) -> Bool {
        switch self {
        case let .switches(isOn): control.kind == .onOffSwitch && control.isOn == isOn
        case let .role(kind): kind == nil || control.kind == kind
        case let .named(name, kind):
            (kind == nil || kind == control.kind) && control.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        case let .filter(text): control.name.localizedStandardContains(text)
        }
    }
}
