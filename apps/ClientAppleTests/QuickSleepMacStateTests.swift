import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("The state of a Mac after a quick Sleep", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct QuickSleepMacStateTests {
    @Test("A Mac that may sleep says Asleep and gets no check when its Session drops [control:uncertain-sleep-state]")
    func uncertainSleepSaysAsleep() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        try await connectBook(harness)
        let sleepGate = loseTheAnswer(on: store)
        let sleeping = Task { await harness.sleepBook() }
        await sleepGate.waitUntilEntered()
        await dropTheSession(of: store)

        await store.checkMacs()
        #expect(!harness.effects.entries.contains("probe 192.168.1.21"))
        await sleepGate.release()
        #expect(await sleeping.value == .failed(.replyUncertain))
        await store.checkMacs()

        #expect(store.firstScreen.facts[harness.book.publicKeyHex]?.condition == .asleep)
        #expect(!harness.effects.entries.contains("probe 192.168.1.21"))
        #expect(harness.effects.entries.contains("probe 192.168.1.20"))
    }

    @Test("A refused Sleep after a Sleep with no answer keeps the reconnect [control:refusal-proves-awake]")
    func refusedSleepProvesThatTheMacIsAwake() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        try await connectBook(harness)
        await loseTheAnswer(on: store).release()
        #expect(await harness.sleepBook() == .failed(.replyUncertain))
        store.shortPowerQUICSenderOverride = { request, _, _ in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedNotReady)
        }
        #expect(await harness.sleepBook() == .failed(.hostNotReady))

        await dropTheSession(of: store)
        await store.failoverTask?.value

        #expect(harness.effects.entries.contains("probe 192.168.1.21"))
        #expect(store.firstScreen.facts[harness.book.publicKeyHex]?.condition != .asleep)
    }

    private func connectBook(_ harness: PlanHarness) async throws {
        try await harness.store.connect(to: harness.book)
        try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
    }

    private func dropTheSession(of store: WorkspaceStore) async {
        await store.tearDownDroppedSession(
            reason: "Wi-Fi connection lost",
            token: store.activeSessionToken,
            allowAutoFailover: true
        )
    }

    private func loseTheAnswer(on store: WorkspaceStore) -> LifecycleGate {
        let gate = LifecycleGate()
        store.shortPowerQUICSenderOverride = { _, _, _ throws(NetworkAdapterError) in
            await gate.enterAndWait()
            throw .powerActionReplyUncertain("reply lost")
        }
        return gate
    }
}
