import Foundation

public struct UndoLedger: Equatable, Sendable {
    public struct Place: Equatable, Sendable {
        public let app: String
        public let bundleID: String
        public let windowTitle: String?

        public init(app: String, bundleID: String, windowTitle: String? = nil) {
            self.app = app
            self.bundleID = bundleID
            self.windowTitle = windowTitle
        }
    }

    public enum Entry: Equatable, Sendable {
        case windowMove(Place, spot: WindowSpot)
        case appSwitch(from: Place, to: Place)
        case scroll(Place, start: Double, target: Double)
        case toggle(Place, control: String, wasOn: Bool)
        case textAppend(Place, field: String, text: String)

        public var place: Place {
            switch self {
            case let .windowMove(place, _), let .scroll(place, _, _), let .toggle(place, _, _),
                 let .textAppend(place, _, _): place
            case let .appSwitch(_, to): to
            }
        }

        public var appName: String { place.app }
        public var bundleID: String { place.bundleID }
    }

    public enum UndoStep: Equatable, Sendable {
        case restoreWindow(Place)
        case switchApp(Place)
        case restoreScroll(Place, start: Double, target: Double)
        case revertToggle(Place, control: String, on: Bool)
        case menuUndo(Place, field: String)
        case empty

        public var isKnownReversible: Bool {
            switch self {
            case .restoreWindow, .switchApp, .restoreScroll, .revertToggle: true
            case .menuUndo, .empty: false
            }
        }
    }

    public static let maximum = 20

    public private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }
    public var latest: Entry? { entries.last }

    public mutating func record(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.maximum {
            entries.removeFirst(entries.count - Self.maximum)
        }
    }

    public func peekUndo() -> UndoStep {
        guard let entry = entries.last else { return .empty }
        return Self.step(for: entry)
    }

    @discardableResult
    public mutating func commitUndo() -> Entry? {
        entries.popLast()
    }

    public mutating func undoLast() -> UndoStep {
        guard let entry = entries.popLast() else { return .empty }
        return Self.step(for: entry)
    }

    public mutating func clear() {
        entries.removeAll()
    }

    private static func step(for entry: Entry) -> UndoStep {
        switch entry {
        case let .windowMove(place, _): .restoreWindow(place)
        case let .appSwitch(from, _): .switchApp(from)
        case let .scroll(place, start, target): .restoreScroll(place, start: start, target: target)
        case let .toggle(place, control, wasOn): .revertToggle(place, control: control, on: wasOn)
        case let .textAppend(place, field, _): .menuUndo(place, field: field)
        }
    }
}
