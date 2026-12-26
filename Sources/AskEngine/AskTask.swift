import CoreProtocol
import Foundation

public struct AskTask: Sendable {
    public enum Wait: Equatable, Sendable {
        case nothing
        case choice([ScreenControl], AskMethod)
        case text(ScreenControl, AskMethod)
    }

    public static let longestSilence = Duration.seconds(2)

    public let id: UUID
    public let request: String
    public private(set) var wait = Wait.nothing
    private var lastSign: ContinuousClock.Instant

    public init(id: UUID, request: String, at now: ContinuousClock.Instant) {
        self.id = id
        self.request = request
        lastSign = now
    }

    public mutating func noteSign(at now: ContinuousClock.Instant) {
        lastSign = max(lastSign, now)
    }

    public func isSilent(at now: ContinuousClock.Instant) -> Bool {
        now - lastSign >= Self.longestSilence
    }

    public mutating func wait(for next: Wait) {
        wait = next
    }

    public mutating func takeChoice(_ index: Int) -> (control: ScreenControl, method: AskMethod)? {
        guard case let .choice(controls, method) = wait, controls.indices.contains(index) else {
            return nil
        }
        wait = .nothing
        return (controls[index], method)
    }

    public mutating func takeTextField() -> (control: ScreenControl, method: AskMethod)? {
        guard case let .text(control, method) = wait else {
            return nil
        }
        wait = .nothing
        return (control, method)
    }
}
