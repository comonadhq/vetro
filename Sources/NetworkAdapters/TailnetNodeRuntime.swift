import Foundation
import TransportCore

actor TailnetNodeRuntime {
    let driver: any TailnetNodeDriver
    let configuration: TailnetNodeConfiguration
    private(set) var state: TailnetNodeState = .stopped
    private var subscribers: [UUID: AsyncStream<TailnetNodeState>.Continuation] = [:]
    private var snapshotTask: Task<Void, Never>?

    init(driver: any TailnetNodeDriver, configuration: TailnetNodeConfiguration) {
        self.driver = driver
        self.configuration = configuration
    }

    func stateUpdates() -> AsyncStream<TailnetNodeState> {
        fatalError("not implemented")
    }

    func ensureStarted() async throws(TailnetDriverError) {
        fatalError("not implemented")
    }

    func signIn() async throws(TailnetDriverError) {
        fatalError("not implemented")
    }

    func signOut() async {
        fatalError("not implemented")
    }

    func stop() async {
        fatalError("not implemented")
    }

    func settledState(within _: Duration) async -> TailnetNodeState {
        fatalError("not implemented")
    }

    private func apply(_: TailnetBackendSnapshot) {
        fatalError("not implemented")
    }
}
