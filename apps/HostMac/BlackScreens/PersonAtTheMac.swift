import AppKit

struct LocalMacEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case key(code: UInt16, letter: String?, holdsControlAndCommand: Bool)
        case click
        case scroll
        case move(dx: Double, dy: Double)
    }

    let kind: Kind
    let sourceProcessID: Int64
    let seconds: Double
}

struct PersonAtTheMacRule: Equatable, Sendable {
    static let distance = 40.0
    static let time = 1.0

    private static let keyOfTheLockShortcut: UInt16 = 12

    private struct Step: Equatable, Sendable {
        let seconds: Double
        let start: CGPoint
    }

    private var place = CGPoint.zero
    private var steps: [Step] = []

    mutating func isPerson(_ event: LocalMacEvent) -> Bool {
        guard event.sourceProcessID == 0 else {
            return false
        }
        switch event.kind {
        case let .key(code, letter, holdsControlAndCommand):
            return !(holdsControlAndCommand && (letter == "q" || code == Self.keyOfTheLockShortcut))
        case .click, .scroll:
            return true
        case let .move(dx, dy):
            return isFar(movedBy: CGPoint(x: dx, y: dy), at: event.seconds)
        }
    }

    private mutating func isFar(movedBy move: CGPoint, at seconds: Double) -> Bool {
        steps.removeAll { seconds - $0.seconds >= Self.time }
        steps.append(Step(seconds: seconds, start: place))
        place = CGPoint(x: place.x + move.x, y: place.y + move.y)
        return steps.contains { hypot(place.x - $0.start.x, place.y - $0.start.y) >= Self.distance }
    }
}

@MainActor
protocol LocalEventMonitoring: AnyObject {
    func start(_ onEvent: @escaping @MainActor (LocalMacEvent) -> Void) -> Bool
    func stop()
}

@MainActor
final class SystemLocalEventMonitor: LocalEventMonitoring {
    private static let kinds: NSEvent.EventTypeMask = [
        .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved
    ]

    private var monitors: [Any] = []

    func start(_ onEvent: @escaping @MainActor (LocalMacEvent) -> Void) -> Bool {
        stop()
        let report = { (event: NSEvent) in
            if let local = LocalMacEvent(event) {
                onEvent(local)
            }
        }
        let otherApps = NSEvent.addGlobalMonitorForEvents(matching: Self.kinds, handler: report)
        let ownWindows = NSEvent.addLocalMonitorForEvents(matching: Self.kinds) { event in
            report(event)
            return event
        }
        monitors = [otherApps, ownWindows].compactMap(\.self)
        return otherApps != nil
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

private extension LocalMacEvent {
    init?(_ event: NSEvent) {
        guard let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) else {
            return nil
        }
        switch event.type {
        case .keyDown:
            kind = .key(
                code: event.keyCode,
                letter: event.charactersIgnoringModifiers?.lowercased(),
                holdsControlAndCommand: event.modifierFlags.isSuperset(of: [.control, .command])
            )
        case .leftMouseDown, .rightMouseDown:
            kind = .click
        case .scrollWheel:
            kind = .scroll
        case .mouseMoved:
            kind = .move(dx: event.deltaX, dy: event.deltaY)
        default:
            return nil
        }
        sourceProcessID = source
        seconds = event.timestamp
    }
}
