import CoreProtocol
import Foundation

struct PencilStrokeEngine: Equatable, Sendable {
    static let nearSeconds: TimeInterval = 0.1

    enum Mode: Equatable, Sendable {
        case away
        case near
        case down
    }

    private(set) var mode = Mode.away

    mutating func began(_ samples: [PencilSample]) -> [InputEvent] {
        guard !samples.isEmpty else {
            return []
        }
        mode = .down
        return Self.events(samples, first: PencilInput.down)
    }

    mutating func moved(_ samples: [PencilSample]) -> [InputEvent] {
        mode == .down ? Self.events(samples, first: PencilInput.move) : []
    }

    mutating func ended(_ samples: [PencilSample]) -> [InputEvent] {
        guard mode == .down else {
            return []
        }
        mode = .near
        let lastCount = min(samples.count, PencilInput.maxSamples)
        let last = Array(samples.suffix(lastCount))
        return Self.events(samples.dropLast(lastCount), first: PencilInput.move)
            + [.device(.pencil(last.isEmpty ? .cancel : .up(last)))]
    }

    mutating func cancelled() -> [InputEvent] {
        guard mode == .down else {
            return []
        }
        mode = .near
        return [.device(.pencil(.cancel))]
    }

    mutating func hovered(_ sample: PencilSample) -> [InputEvent] {
        guard mode != .down else {
            return []
        }
        mode = .near
        return [.device(.pencil(.hover(sample)))]
    }

    mutating func left() -> [InputEvent] {
        guard mode == .near else {
            return []
        }
        mode = .away
        return [.device(.pencil(.leave))]
    }

    private static func events(
        _ samples: some Collection<PencilSample>,
        first: ([PencilSample]) -> PencilInput
    ) -> [InputEvent] {
        var rest = Array(samples)
        var events: [InputEvent] = []
        while !rest.isEmpty {
            let part = Array(rest.prefix(PencilInput.maxSamples))
            rest.removeFirst(part.count)
            events.append(.device(.pencil(events.isEmpty ? first(part) : .move(part))))
        }
        return events
    }
}
