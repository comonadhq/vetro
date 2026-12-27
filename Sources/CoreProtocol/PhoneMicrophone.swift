import Foundation

public struct MicrophoneQuestion: Hashable, Sendable {
    public let revision: UInt32
    public let listeners: [MicrophoneListener]

    public init(revision: UInt32, listeners: [MicrophoneListener]) {
        self.revision = revision
        self.listeners = listeners
    }
}

public struct PhoneMicrophone: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case off
        case asks(MicrophoneQuestion)
        case starts
        case on
    }

    public enum Effect: Equatable, Sendable {
        case startCapture
        case stopCapture
        case tellMac(isOn: Bool, revision: UInt32)
    }

    public private(set) var phase = Phase.off
    private var listeners = MicrophoneListeners.none
    private var allowed: Set<UInt32> = []
    private var refused: Set<UInt32> = []

    public init() {}

    public mutating func listenersChanged(to next: MicrophoneListeners) -> [Effect] {
        guard next.revision > listeners.revision else {
            return []
        }
        listeners = next
        if next.endsConsent {
            allowed.removeAll()
        }
        let present = Set(next.all.map(\.id))
        refused.formIntersection(present)
        guard !present.isEmpty else {
            return stopCapture()
        }
        let asked = next.all.filter { $0.id == MicrophoneListener.others.id || !allowed.contains($0.id) }
        guard refused.isEmpty else {
            return stopCapture() + [answer(false)]
        }
        guard !asked.isEmpty else {
            return resume()
        }
        let effects = stopCapture()
        phase = question(for: asked)
        return effects
    }

    public mutating func personAllowed(_ question: MicrophoneQuestion) -> [Effect] {
        guard phase == .asks(question) else {
            return []
        }
        allowed.formUnion(question.listeners.map(\.id))
        phase = .starts
        return [.startCapture]
    }

    public mutating func personStopped() -> [Effect] {
        switch phase {
        case .off:
            return []
        case let .asks(question):
            refused = Set(question.listeners.map(\.id))
            allowed.subtract(refused)
        case .starts, .on:
            refused = Set(listeners.all.map(\.id))
            allowed.removeAll()
        }
        return stopCapture() + [answer(false)]
    }

    public mutating func captureStarted() -> [Effect] {
        guard phase == .starts else {
            return phase == .on ? [] : [.stopCapture]
        }
        phase = .on
        return [answer(true)]
    }

    public mutating func interrupted() -> [Effect] {
        allowed.removeAll()
        switch phase {
        case .off:
            return []
        case .asks:
            phase = question(for: listeners.all)
            return []
        case .starts, .on:
            phase = question(for: listeners.all)
            return [.stopCapture, answer(false)]
        }
    }

    public mutating func sessionEnded() -> [Effect] {
        defer { self = Self() }
        return stopCapture()
    }

    private mutating func resume() -> [Effect] {
        switch phase {
        case .on:
            return [answer(true)]
        case .starts:
            return []
        case .off, .asks:
            phase = .starts
            return [.startCapture]
        }
    }

    private mutating func stopCapture() -> [Effect] {
        defer { phase = .off }
        return phase == .on || phase == .starts ? [.stopCapture] : []
    }

    private func question(for asked: [MicrophoneListener]) -> Phase {
        .asks(MicrophoneQuestion(revision: listeners.revision, listeners: asked))
    }

    private func answer(_ isOn: Bool) -> Effect {
        .tellMac(isOn: isOn, revision: listeners.revision)
    }
}
