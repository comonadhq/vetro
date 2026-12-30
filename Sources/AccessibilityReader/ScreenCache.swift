import CoreGraphics
import Foundation

struct ScreenCache: Sendable {
    struct Key: Equatable, Sendable {
        let processID: Int32
        let bundleID: String
        let includeUnnamedButtons: Bool
        let includeWindowTitle: Bool
    }

    struct RootSignature: Equatable, Sendable {
        let window: AccessibilityElement
        let title: String
        let frame: CGRect?
        let children: [AccessibilityElement]
    }

    struct Entry: Sendable {
        let key: Key
        let root: RootSignature
        let look: ScreenLook
        let capturedAt: ContinuousClock.Instant
    }

    static let ttl = Duration.milliseconds(1500)
    private var entry: Entry?

    mutating func invalidate() {
        entry = nil
    }

    mutating func lookup(
        key: Key,
        root: RootSignature,
        now: ContinuousClock.Instant,
        inputIdleAge: Duration?
    ) -> ScreenLook? {
        guard let entry, entry.key == key, entry.root == root else { return nil }
        let elapsed = entry.capturedAt.duration(to: now)
        guard elapsed >= .zero, elapsed <= Self.ttl else {
            self.entry = nil
            return nil
        }
        if let inputIdleAge, inputIdleAge <= elapsed {
            self.entry = nil
            return nil
        }
        return entry.look
    }

    mutating func store(_ look: ScreenLook, key: Key, root: RootSignature, at now: ContinuousClock.Instant) {
        guard look.reading.isComplete, look.question == nil else {
            entry = nil
            return
        }
        entry = Entry(key: key, root: root, look: look, capturedAt: now)
    }

    static func systemInputIdleAge() -> Duration? {
        let types: [CGEventType] = [
            .keyDown,
            .leftMouseDown,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseUp,
            .otherMouseDown,
            .otherMouseUp,
            .scrollWheel,
            .flagsChanged
        ]
        var newest: Double?
        for eventType in types {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
            guard seconds.isFinite, seconds >= 0 else { continue }
            newest = newest.map { min($0, seconds) } ?? seconds
        }
        return newest.map { .seconds($0) }
    }
}
