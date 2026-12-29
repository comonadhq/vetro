public enum Capability: String, CaseIterable, Codable, Sendable {
    case openApp = "app.open"
    case focusWindow = "window.focus"
    case placeWindow = "window.place"
    case scroll = "window.scroll"
    case press = "control.press"
    case turnSwitch = "control.switch"
    case typeText = "text.append"
    case runMenu = "menu.run"
    case readWindow = "window.read"
    case locate = "window.locate"
    case openSite = "web.open"

    public enum Effect: Sendable {
        case looks, arranges, acts, writes, shares
    }

    public var effect: Effect {
        switch self {
        case .readWindow, .locate: .looks
        case .openApp, .focusWindow, .placeWindow, .scroll: .arranges
        case .press, .turnSwitch, .runMenu: .acts
        case .typeText: .writes
        case .openSite: .shares
        }
    }

    public var title: String {
        switch self {
        case .openApp: "Open or switch apps"
        case .focusWindow: "Bring a window forward"
        case .placeWindow: "Move and resize a window"
        case .scroll: "Scroll a window"
        case .press: "Press a button by name"
        case .turnSwitch: "Change a switch"
        case .typeText: "Add your words to a field"
        case .runMenu: "Choose a menu command"
        case .readWindow: "Read visible text after you allow it"
        case .locate: "Point to a control"
        case .openSite: "Open an HTTPS address"
        }
    }
}

public enum CapabilityCall: Equatable, Sendable {
    case openApp(String)
    case focusWindow(String)
    case place(WindowSpot)
    case scroll(down: Bool)
    case press(String)
    case turn(String, on: Bool)
    case type(String, field: String?)
    case menu(String)
    case read(String)
    case locate(String)
    case visit(String)

    public var capability: Capability {
        switch self {
        case .openApp: .openApp
        case .focusWindow: .focusWindow
        case .place: .placeWindow
        case .scroll: .scroll
        case .press: .press
        case .turn: .turnSwitch
        case .type: .typeText
        case .menu: .runMenu
        case .read: .readWindow
        case .locate: .locate
        case .visit: .openSite
        }
    }

    var isBoundToApp: Bool {
        switch self {
        case .press, .turn, .type, .menu, .locate: true
        case .openApp, .focusWindow, .place, .scroll, .read, .visit: false
        }
    }

    public var words: String {
        switch self {
        case let .openApp(name): "Launch “\(name)”"
        case let .focusWindow(title): "Switch to window “\(title)”"
        case let .place(spot): spot.words
        case let .scroll(down): down ? "Scroll down" : "Scroll up"
        case let .press(name): "Click \(name)"
        case let .turn(name, on): "Turn \(on ? "on" : "off") \(name)"
        case let .type(text, field): "Type “\(text)”" + (field.map { " into \($0)" } ?? "")
        case let .menu(title): "Menu \(title)"
        case let .read(question): question
        case let .locate(name): "Where is \(name)?"
        case let .visit(address): "Visit \(address)"
        }
    }

    public var title: String {
        switch self {
        case let .openApp(name): "Open \(name)"
        case let .focusWindow(title): "Bring “\(title)” forward"
        case let .place(spot): spot.title
        case let .scroll(down): down ? "Scroll down" : "Scroll up"
        case let .press(name): "Press \(name)"
        case let .turn(name, on): "Turn \(name) \(on ? "on" : "off")"
        case let .type(text, field): "Add “\(text)”" + (field.map { " to \($0)" } ?? "")
        case let .menu(title): "Choose menu \(title)"
        case .read: "Read this window"
        case let .locate(name): "Point to \(name)"
        case let .visit(address): "Open \(address)"
        }
    }

    public init?(_ words: String, apps: AppNames) {
        let text = words.trimmingWhitespace()
        if let call = Self.explicit(text, apps: apps) ?? Self.control(text) {
            self = call
        } else {
            return nil
        }
    }

    private static func explicit(_ text: String, apps: AppNames) -> Self? {
        if let spot = WindowSpot(command: text) { return .place(spot) }
        if let scroll = text.wholeMatch(of: /scroll (up|down)[.!]?/.ignoresCase()) {
            return .scroll(down: scroll.1.lowercased() == "down")
        }
        if let window = text.wholeMatch(of: /(?:switch to|focus) (?:the )?window ["“]([^"”]+)["”]/.ignoresCase()) {
            return .focusWindow(String(window.1))
        }
        if let menu = text.wholeMatch(of: /(?:choose |run )?menu (.+)/.ignoresCase()) { return .menu(String(menu.1)) }
        if let typed = text.wholeMatch(of: /type “([^”]+)”(?: into (.+))?/.ignoresCase()) {
            return .type(String(typed.1), field: typed.2.map(String.init))
        }
        if let typed = text.wholeMatch(of: /dictate “([^”]+)”/.ignoresCase()) {
            return .type(String(typed.1), field: nil)
        }
        if let site = text.wholeMatch(of: /visit (\S+)(?: in .+)?/.ignoresCase()) { return .visit(String(site.1)) }
        if let app = text.wholeMatch(of: /(?:open|launch|switch to|bring forward) (.+)/.ignoresCase()),
           let name = apps.match(String(app.1)) {
            return .openApp(name)
        }
        return nil
    }

    private static func control(_ text: String) -> Self? {
        if let place = text.wholeMatch(of: /where(?: is|['’]s) (?:the )?(.+?)[?.]*/.ignoresCase()) {
            return .locate(String(place.1))
        }
        if let turn = text.wholeMatch(of: /(?:turn|switch) (on|off) (?:the )?(.+?)[.!]?/.ignoresCase()) {
            return .turn(String(turn.2), on: turn.1.lowercased() == "on")
        }
        if let turn = text.wholeMatch(of: /(?:turn|switch) (?:the )?(.+?) (on|off)[.!]?/.ignoresCase()) {
            return .turn(String(turn.1), on: turn.2.lowercased() == "on")
        }
        if let press = text
            .wholeMatch(of: /(?:click|press|tap|choose|select) (?:on )?(?:the )?(.+?)[.!]?/.ignoresCase()) {
            return .press(String(press.1))
        }
        if text.wholeMatch(of: /(?:read|summari[sz]e) .+/.ignoresCase()) != nil { return .read(text) }
        return nil
    }
}

extension String {
    func trimmingWhitespace() -> String {
        String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }

    func folded() -> String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
