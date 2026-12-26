@MainActor
final class NewestWork {
    typealias Work = @MainActor () async -> Void

    private(set) var isRunning = false
    private var waiting: Work?

    nonisolated init() {}

    func run(_ work: @escaping Work) {
        guard !isRunning else {
            waiting = work
            return
        }
        isRunning = true
        Task {
            var next: Work? = work
            while let current = next {
                await current()
                next = waiting
                waiting = nil
            }
            isRunning = false
        }
    }
}
