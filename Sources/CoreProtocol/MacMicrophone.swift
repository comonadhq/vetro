import Foundation

public struct MacMicrophone: Equatable, Sendable {
    public enum Effect: Equatable, Sendable {
        case tellPhone(MicrophoneListeners)
        case openDevice
        case closeDevice
        case play(AudioFramePacket)
    }

    public private(set) var isOn = false
    private var listeners: [MicrophoneListener] = []
    private var told = MicrophoneListeners.none
    private var isStopped = false
    private var isBlocked = false

    public init() {}

    public mutating func listenersChanged(to next: [MicrophoneListener]) -> [Effect] {
        listeners = next
        isStopped = isStopped && !next.isEmpty
        return show()
    }

    public mutating func blockChanged(to isBlocked: Bool) -> [Effect] {
        guard isBlocked != self.isBlocked else {
            return []
        }
        self.isBlocked = isBlocked
        return isBlocked ? endConsent() : show()
    }

    public mutating func phoneAnswered(isOn: Bool, revision: UInt32) -> [Effect] {
        guard revision == told.revision, !told.all.isEmpty else {
            return []
        }
        guard isOn else {
            return close()
        }
        guard !self.isOn else {
            return []
        }
        self.isOn = true
        return [.openDevice]
    }

    public func received(_ packet: AudioFramePacket) -> [Effect] {
        isOn && packet.isVoice ? [.play(packet)] : []
    }

    public mutating func phoneWentAway() -> [Effect] {
        close()
    }

    public mutating func stoppedOnTheMac() -> [Effect] {
        isStopped = !listeners.isEmpty
        return endConsent()
    }

    public mutating func sessionEnded() -> [Effect] {
        defer { self = Self() }
        return close()
    }

    private mutating func show() -> [Effect] {
        let shown = isStopped || isBlocked ? [] : listeners
        guard shown != told.all || shown.contains(.others) else {
            return []
        }
        return close() + tell(shown)
    }

    private mutating func endConsent() -> [Effect] {
        told.all.isEmpty ? [] : close() + tell([], endsConsent: true)
    }

    private mutating func close() -> [Effect] {
        defer { isOn = false }
        return isOn ? [.closeDevice] : []
    }

    private mutating func tell(_ listeners: [MicrophoneListener], endsConsent: Bool = false) -> [Effect] {
        told = MicrophoneListeners(revision: told.revision &+ 1, endsConsent: endsConsent, all: listeners)
        return [.tellPhone(told)]
    }
}
