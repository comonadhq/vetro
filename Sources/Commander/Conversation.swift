import Foundation

public struct Conversation: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case done, unconfirmed, shown, changed, stopped, missed
    }

    public struct Turn: Equatable, Identifiable, Sendable {
        public let id: Int
        public internal(set) var said: String
        public internal(set) var understood: String?
        public internal(set) var result: Result?
    }

    public struct Toggle: Equatable, Sendable {
        public let name: String
        public let isOn: Bool
    }

    public struct Subject: Equatable, Sendable {
        public internal(set) var app: String?
        public internal(set) var earlierApp: String?
        public internal(set) var control: String?
        public internal(set) var toggle: Toggle?
        public internal(set) var field: String?
        public internal(set) var last: [CapabilityCall] = []

        public init() {}

        public mutating func expect(_ call: CapabilityCall) {
            last = [call]
            note(call)
        }

        mutating func follow(to name: String) {
            guard let app, app != name else { return arrive(at: name) }
            (control, toggle, field) = (nil, nil, nil)
            if last.first?.isBoundToApp == true { last = [] }
            arrive(at: name)
        }

        mutating func arrive(at name: String) {
            guard app != name else { return }
            earlierApp = app
            app = name
        }

        mutating func note(_ call: CapabilityCall) {
            switch call {
            case let .openApp(name):
                arrive(at: name)
                (control, toggle, field) = (nil, nil, nil)
            case let .press(name), let .locate(name): control = name
            case let .turn(name, on): toggle = Toggle(name: name, isOn: on)
            case let .type(_, name): field = name ?? field
            case .focusWindow: (control, toggle, field) = (nil, nil, nil)
            case .place, .scroll, .menu, .read, .visit: break
            }
        }
    }

    public static let mostTurns = 12
    public static let longestPause = Duration.seconds(300)

    public private(set) var turns: [Turn] = []
    public private(set) var subject = Subject()
    private var count = 0
    private var isOpen = false
    private var heardAt: ContinuousClock.Instant?

    public init() {}

    public mutating func hear(
        _ said: String, as understood: String?, in app: String, at now: ContinuousClock.Instant
    ) {
        forget(at: now)
        heardAt = now
        subject.follow(to: app)
        count += 1
        isOpen = true
        turns.append(Turn(id: count, said: said, understood: understood == said ? nil : understood))
        turns.removeFirst(max(0, turns.count - Self.mostTurns))
    }

    public mutating func finish(_ call: CapabilityCall) {
        subject.last = isOpen ? [call] : subject.last + [call]
        isOpen = false
        subject.note(call)
    }

    public mutating func extend(_ said: String, as steps: [String]) {
        guard let index = turns.indices.last else { return }
        let first = turns[index].understood ?? turns[index].said
        turns[index].said += " " + said
        turns[index].understood = ([first] + steps).joined(separator: ", ")
    }

    public mutating func end(_ result: Result) {
        guard let index = turns.indices.last, turns[index].result == nil else { return }
        turns[index].result = result
    }

    public mutating func forget(at now: ContinuousClock.Instant) {
        guard let heardAt, heardAt.duration(to: now) > Self.longestPause else { return }
        clear()
    }

    public mutating func clear() {
        turns = []
        subject = Subject()
        heardAt = nil
        isOpen = false
    }
}
