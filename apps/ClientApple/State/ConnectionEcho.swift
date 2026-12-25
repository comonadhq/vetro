import Foundation

@MainActor
final class ConnectionEcho {
    private static let tries = 3

    private var lastTag: UInt64 = 0
    private var isStopped = false
    private let answerLimit: Duration
    private var open: (tag: UInt64, answer: CheckedContinuation<Bool, Never>)?

    init(answerLimit: Duration = .seconds(1)) {
        self.answerLimit = answerLimit
    }

    func shortestRoundTrip(send: @escaping @MainActor (UInt64) async -> Void) async -> Duration? {
        var shortest: Duration?
        isStopped = false
        for _ in 0 ..< Self.tries where !isStopped {
            lastTag += 1
            let tag = lastTag
            let timer = Task {
                try await Task.sleep(for: answerLimit)
                end(tag, isAnswered: false)
            }
            let start = ContinuousClock.now
            let isAnswered = await withCheckedContinuation { answer in
                open?.answer.resume(returning: false)
                open = (tag, answer)
                Task { await send(tag) }
            }
            timer.cancel()
            guard isAnswered else {
                return shortest
            }
            let time = ContinuousClock.now - start
            shortest = min(shortest ?? time, time)
        }
        return shortest
    }

    func stop() {
        isStopped = true
        if let open {
            end(open.tag, isAnswered: false)
        }
    }

    func receive(_ tag: UInt64) {
        end(tag, isAnswered: true)
    }

    private func end(_ tag: UInt64, isAnswered: Bool) {
        guard let current = open, current.tag == tag else {
            return
        }
        open = nil
        current.answer.resume(returning: isAnswered)
    }
}
