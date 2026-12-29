import Foundation

struct DesktopPhrases {
    struct Chunk {
        let samples: [Float]
        let final: Bool
    }

    static let earlyPause = 3200

    private var lead: [Float] = []
    private var samples: [Float] = []
    private var spoken = 0
    private var silence = 0
    private var lastPartial = 0
    private var floor: Float = 0.001

    mutating func append(_ block: [Float]) -> Chunk? {
        guard !block.isEmpty else { return nil }
        let level = (block.reduce(Float.zero) { $0 + $1 * $1 } / Float(block.count)).squareRoot()
        let voice = level > max(0.004, floor * 3)
        if voice {
            if samples.isEmpty {
                samples = lead
                lead.removeAll(keepingCapacity: true)
            }
            spoken += block.count
            silence = 0
        } else if samples.isEmpty {
            floor = min(0.012, floor * 0.94 + level * 0.06)
            lead.append(contentsOf: block)
            if lead.count > 4800 { lead.removeFirst(lead.count - 4800) }
            return nil
        } else {
            silence += block.count
        }
        samples.append(contentsOf: block)
        if silence >= 8800 || samples.count >= 240_000 { return finish() }
        if !voice, spoken >= 2400, silence >= Self.earlyPause, silence - block.count < Self.earlyPause,
           samples.count - silence > lastPartial {
            lastPartial = samples.count
            return Chunk(samples: samples, final: false)
        }
        guard voice, spoken >= 2400, samples.count - lastPartial >= 16000 else { return nil }
        lastPartial = samples.count
        return Chunk(samples: samples, final: false)
    }

    mutating func finish() -> Chunk? {
        defer {
            samples = []
            spoken = 0
            silence = 0
            lastPartial = 0
        }
        guard spoken >= 1600 else { return nil }
        return Chunk(samples: samples, final: true)
    }

    static func listen(
        _ stream: AsyncThrowingStream<[Float], any Error>,
        partials: Bool = true,
        allowed: @escaping @MainActor @Sendable () -> Bool,
        recognize: @Sendable ([Float]) async throws -> String,
        send: @Sendable (DictationStreamEvent) -> Void
    ) async {
        var phrases = DesktopPhrases()
        func deliver(_ chunk: Chunk) async throws {
            guard partials || chunk.final else { return }
            let words = try await recognize(chunk.samples)
            try Task.checkCancellation()
            guard await allowed() else { throw DictationBackendError.permissionDenied }
            send(chunk.final ? .finalized(words) : .volatile(words))
        }
        do {
            for try await block in stream {
                try Task.checkCancellation()
                guard await allowed() else { throw DictationBackendError.permissionDenied }
                if let chunk = phrases.append(block) { try await deliver(chunk) }
            }
            try Task.checkCancellation()
            if let tail = phrases.finish(), await allowed() { try await deliver(tail) }
        } catch DictationBackendError.permissionDenied {
            send(.interrupted(.permissionLost))
        } catch {
            if !Task.isCancelled { send(.interrupted(.audioUnavailable)) }
        }
    }
}
