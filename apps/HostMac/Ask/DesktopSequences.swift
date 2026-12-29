import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

enum SearchSite {
    static func destination(_ site: String, query: String) -> URL? {
        let host: String
        let path: String
        let parameter: String
        switch site.lowercased() {
        case "youtube": (host, path, parameter) = ("www.youtube.com", "/results", "search_query")
        case "google": (host, path, parameter) = ("www.google.com", "/search", "q")
        case "wikipedia": (host, path, parameter) = ("en.wikipedia.org", "/w/index.php", "search")
        case "github": (host, path, parameter) = ("github.com", "/search", "q")
        case "duckduckgo": (host, path, parameter) = ("duckduckgo.com", "/", "q")
        default: return nil
        }
        let words = query.trimmingCharacters(in: .init(charactersIn: " \"“”"))
        guard !words.isEmpty else { return nil }
        var address = URLComponents()
        address.scheme = "https"
        address.host = host
        address.path = path
        address.queryItems = [URLQueryItem(name: parameter, value: words)]
        address.percentEncodedQuery = address.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: ";", with: "%3B")
        return address.url
    }
}

enum CalculatorTask {
    private static let reset = "Press All Clear in Calculator"
    private static let names = [
        "+": ["+", "add", "plus"], "−": ["−", "-", "minus", "subtract"],
        "×": ["×", "*", "multiply", "times"], "÷": ["÷", "/", "divide"],
        "=": ["=", "equals", "equal"], ".": [".", "decimal", "decimal point"]
    ]

    static func parse(_ words: String) -> [String]? {
        let expression = /(?:calculate |compute )?([0-9]{1,7}(?:\.[0-9]+)?) *([-+*\/×÷−]) *([0-9]{1,7}(?:\.[0-9]+)?)/
        let contents: String
        if let math = words.wholeMatch(of: expression.ignoresCase()) {
            contents = String(math.1) + String(math.2) + String(math.3)
        } else if let sum = words.wholeMatch(of: /add ([0-9]{1,7}) (?:and|to) ([0-9]{1,7})/.ignoresCase()) {
            contents = String(sum.1) + "+" + String(sum.2)
        } else {
            return nil
        }
        return [reset] + (contents + "=").map { "Press \($0) in Calculator" }
    }

    static func isCalculator(_ look: ScreenLook) -> Bool {
        look.reading.app.bundleID.value == "com.apple.calculator"
    }

    private static func isReady(_ look: ScreenLook) -> Bool {
        isCalculator(look) && look.reading.isComplete && !look.reading.isQuestion && !look.reading.hasWebContent
    }

    static func isKey(_ control: ScreenControl, in look: ScreenLook) -> Bool {
        guard isReady(look), control.kind == .button else { return false }
        let name = control.name.lowercased()
        return Int(name).map { 0 ... 9 ~= $0 } ?? names.values.contains { $0.contains(name) }
    }

    static func keys(for words: String, in look: ScreenLook) -> [ScreenControl]? {
        let step = words.wholeMatch(of: /Press (.) in Calculator/.ignoresCase())
        let calculator = isCalculator(look)
        let short = calculator ? words.wholeMatch(of: /Press (.)/.ignoresCase()) : nil
        let titles: [String]
        if words.caseInsensitiveCompare(reset) == .orderedSame {
            titles = ["ac", "all clear", "clear all", "clear all (or press escape)"]
        } else if let symbol = step?.1 ?? short?.1 {
            let button = String(symbol)
            titles = names.values.first { $0.contains(button) } ?? (Int(button) == nil ? [] : [button])
        } else {
            return nil
        }
        guard isReady(look) else { return [] }
        return look.locatedControls.filter {
            $0.kind == .button && titles.contains($0.name.lowercased())
        }
    }
}

extension DesktopAsk {
    func handleSequence(_ next: Request, in look: ScreenLook, on mac: HostSessionController) -> Bool {
        if requestField(next, in: look) { return true }
        if let digits = CalculatorTask.keys(for: next.words, in: look) {
            guard digits.count == 1, let target = digits.first else {
                finish(.unclear)
                return true
            }
            take(.step(target, .press, .exactName), on: mac)
            return true
        }
        guard next.front.opensWebPages, !look.reading.isQuestion, currentMode == .review,
              let query = Self.linkQuery(next.words) else { return false }
        let results = look.locatedControls.filter {
            $0.kind == .link && $0.isMadeByPage && (query.isEmpty || $0.name.localizedStandardContains(query))
        }
        let list = results.sorted {
            guard let first = look.frame(of: $0), let second = look.frame(of: $1) else { return $0.id < $1.id }
            return (first.minY, first.minX) < (second.minY, second.minX)
        }
        if list.isEmpty {
            finish(.nothingFound)
        } else {
            phase = .choose(Array(list.prefix(30)), .exactName)
        }
        return true
    }

    private func requestField(_ next: Request, in look: ScreenLook) -> Bool {
        if let field = NamedField(next.words) {
            requestNamedField(field, in: look)
            return true
        }
        if DesktopPlan.asksForField(next.words) {
            let fields = look.locatedControls.filter { $0.kind == .field }
            guard !look.reading.isQuestion, !fields.isEmpty else {
                finish(.nothingFound)
                return true
            }
            phase = .choose(fields, .exactName)
            return true
        }
        let prompt = /(?:add text to|append text to|enter text in(?:to)?|type in(?:to)?) (?:the )?(.+?)(?: field)?/
        guard let match = next.words.wholeMatch(of: prompt.ignoresCase()) else { return false }
        let name = match.1.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        let fields = look.locatedControls.filter {
            $0.kind == .field && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        guard !fields.isEmpty else {
            finish(.nothingFound)
            return true
        }
        if fields.count == 1, let item = fields.first, look.reading.isComplete {
            phase = currentMode == .review ? .text(item, .exactName) : .show(item, .exactName)
        } else {
            phase = .choose(fields, .exactName)
        }
        return true
    }

    private static func linkQuery(_ input: String) -> String? {
        let prefix = /^(?:open|choose|show|follow|review|click) (?:the )?(?:first |top )?(?:search )?/
        let query = /(?:links?|results?)(?: (?:called |for |matching )?(.+))?/
        let phrase = input.replacing(prefix.ignoresCase(), with: "")
        guard phrase != input, let match = phrase.wholeMatch(of: query.ignoresCase()) else { return nil }
        return match.1.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”")) } ?? ""
    }

    func canInspectLink(_ item: ScreenControl, on mac: HostSessionController) -> Bool {
        item.kind == .link && item.isMadeByPage && currentMode == .review && skillAllows(.openSite)
            && request?.front.opensWebPages == true
            && !mac.ask.services.assistant.showOnly && !mac.ask.services.link.isPending
    }

    func inspectLink(_ item: ScreenControl, on mac: HostSessionController) async {
        guard case let .show(selected, _) = phase, selected == item, canInspectLink(item, on: mac),
              let request, let look = request.look, canContinue(request, on: mac) else { return }
        phase = .looking
        let source = await mac.accessibilityReader.link(item, in: look, while: request.permission(on: mac))
        guard canContinue(request, on: mac) else { return }
        guard let source, source.url.scheme == "https",
              let site = DesktopSite.resolve("Visit " + source.url.absoluteString, from: request.front),
              site.bundle == request.front.app.bundleID.value,
              mac.ask.services.preferences.permits(site.bundle) else { return finish(.unconfirmed) }
        request.link = source
        phase = .site(site)
    }
}

extension DesktopAsk {
    func requestRow(_ next: Request, in look: ScreenLook) -> Bool {
        let pattern = /(.+?) (?:next to|beside|in the row (?:for|with)|for) ["“]([^"”]+)["”]/
        guard currentMode == .review, !look.reading.isQuestion,
              let match = next.words.wholeMatch(of: pattern.ignoresCase()),
              match.1.prefixMatch(of: /(?:click|press|choose|turn|type|select|show)[ ]/.ignoresCase()) != nil
        else {
            return false
        }
        phase = .rowConsent(String(match.1), String(match.2))
        return true
    }

    func resolveRow(on mac: HostSessionController) async {
        guard case let .rowConsent(command, title) = phase, let request, let look = request.look,
              canContinue(request, on: mac) else { return }
        phase = .looking
        let valid = request.permission(on: mac)
        let inspection = await mac.accessibilityReader.inspectWindow(request.front, readingText: true, while: valid)
        guard canContinue(request, on: mac) else { return }
        guard let label = inspection?.uniqueLabel(title), look.reading.isComplete, valid() else {
            return finish(.unclear)
        }
        let row = label.value.frame
        let controls = look.locatedControls.filter { item in
            guard let box = look.frame(of: item) else { return false }
            return ScreenLook.aligned(box, with: row)
        }
        let focused = ScreenReading(
            app: look.reading.app,
            controls: controls,
            isQuestion: false,
            hasWebContent: look.reading.hasWebContent,
            isComplete: true
        )
        let result = await AskFinder(model: nil).find(command, in: focused)
        guard canContinue(request, on: mac) else { return }
        if case .choose = result { return finish(.unclear) }
        request.label = label
        take(result, on: mac)
    }
}

struct NamedField {
    let command: String
    let value: String
    private let labels: Set<String>

    init?(_ words: String) {
        guard let open = words.firstIndex(where: { DesktopPlan.pairs[$0] != nil }),
              let closing = DesktopPlan.pairs[words[open]],
              let close = words[words.index(after: open)...].firstIndex(of: closing) else { return nil }
        let literal = words[open ... close]
        let before = words[..<open]
        let after = words[words.index(after: close)...]
        let entry = /(?:enter|type|write|put) +/
        let fill = /(?:fill|set) +(?:the +)?(.+?)(?: +field)? +(?:with|to) +/
        let label: Substring
        if before.wholeMatch(of: entry.ignoresCase()) != nil {
            let again = /^ +as +[\p{L}\p{M} -]+, *(?:type|put|enter) +it/
            let location = after.replacing(again.ignoresCase(), with: "")
            let target = /[ ]+in(?:to)? +(?:the +)?(.+?)(?: +field)?[.!?]?/
            guard let match = location.wholeMatch(of: target.ignoresCase()) else { return nil }
            label = match.1
        } else if let match = before.wholeMatch(of: fill.ignoresCase()), after.isEmpty || after == "." {
            label = match.1
        } else {
            return nil
        }
        let name = label.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        guard literal.count > 2, !name.isEmpty else { return nil }
        command = "Type \(literal) into \(name)"
        value = String(literal.dropFirst().dropLast())
        let key = Self.key(name)
        labels = switch key {
        case "to", "recipient": ["to", "recipient", "recipients"]
        case "subject": ["subject"]
        case "body": ["body", "message body"]
        default: [key]
        }
    }

    func matches(_ control: ScreenControl) -> Bool {
        control.kind == .field && labels.contains(Self.key(control.name))
    }

    private static func key(_ name: String) -> String {
        name.lowercased().replacing(/[:：]$/, with: "").trimmingCharacters(in: .whitespaces)
    }
}

extension DesktopAsk {
    private func requestNamedField(_ field: NamedField, in look: ScreenLook) {
        guard let window = look.window, formWindow == nil || formWindow == window,
              !look.reading.isQuestion else { return finish(.changed) }
        formWindow = window
        let fields = look.locatedControls.filter(field.matches)
        guard !fields.isEmpty else {
            let others = look.locatedControls.filter { $0.kind == .field }
            guard talk.isSpoken, !others.isEmpty, currentScope == nil else { return finish(.nothingFound) }
            phase = .choose(others, .exactName)
            return
        }
        if fields.count == 1, let item = fields.first, look.reading.isComplete {
            phase = currentMode == .review ? .review(item, .type(field.value), .exactName) : .show(item, .exactName)
        } else {
            phase = .choose(fields, .exactName)
        }
    }
}
