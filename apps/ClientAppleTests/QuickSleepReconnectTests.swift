import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("The reconnect while a quick Sleep runs", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct QuickSleepReconnectTests {
    @Test("A quick Sleep stops the reconnect to that Mac [control:quick-sleep-ends-reconnect]")
    func quickSleepStopsAWaitingReconnect() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        waitForANetwork(harness)

        #expect(await harness.sleepBook() == .succeeded(
            HostPowerUpdate(hostID: harness.bookID, hostName: "MacBook Pro", powerState: .asleep)
        ))
        await findANetwork(store)

        #expect(store.failoverStatus == .idle)
        #expect(store.endedSession?.end == .macSlept)
        #expect(harness.effects.entries == ["sleep"])
    }

    @Test("A quick Sleep replaces an older card of that Mac only [control:client-end-quick-sleep]")
    func quickSleepReplacesAnOlderCard() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store

        store.showSessionEnd(.networkFailed, of: harness.studio)
        _ = await harness.sleepBook()
        #expect(store.endedSession?.end == .networkFailed)
        store.showSessionEnd(.networkFailed, of: harness.book)
        _ = await harness.sleepBook()

        #expect(store.endedSession?.end == .macSlept)
        #expect(store.endedSession?.macName == "MacBook Pro")
    }

    @Test("A reconnect in progress closes when a quick Sleep starts [control:quick-sleep-closes-dial]")
    func quickSleepClosesARunningReconnect() async throws {
        let dial = FailoverStepGate()
        let transport = ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.21:54321": .pauseConnect(gate: dial, welcomeHost: "MacBook Pro")]
        )
        let harness = try await PlanHarness.make(mode: .selfBuilt, transport: transport)
        let store = harness.store
        store.beginAutomaticFailover(for: harness.book)
        let reconnect = store.failoverTask
        await dial.waitUntilEntered()
        let answer = answerSleep(with: .done, on: store)

        let sleeping = Task { await harness.sleepBook() }
        await answer.waitUntilEntered()
        await dial.release()
        await reconnect?.value
        #expect(await transport.closed)
        #expect(store.failoverTask == nil)
        await answer.release()
        _ = await sleeping.value

        #expect(store.connectionState == .disconnected)
        #expect(store.failoverStatus == .idle)
    }

    @Test("A new network starts no dial until the Mac refuses the quick Sleep [control:refused-sleep-reconnects]")
    func refusedSleepReconnectsAgain() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let gate = answerSleep(with: .refusedViewOnly, on: store)
        waitForANetwork(harness)
        let sleeping = Task { await harness.sleepBook() }
        await gate.waitUntilEntered()

        await findANetwork(store)
        #expect(harness.effects.entries.isEmpty)
        await gate.release()

        #expect(await sleeping.value == .failed(.hostViewOnly))
        await store.failoverTask?.value
        #expect(harness.effects.entries == ["probe 192.168.1.21", "dial 192.168.1.21"])
    }

    @Test(
        "A quick Lock, or a quick Sleep of another Mac, keeps the reconnect [control:other-action-keeps-reconnect]",
        arguments: [HostPowerControlAction.lock, .sleep]
    )
    func otherActionsKeepTheReconnect(_ action: HostPowerControlAction) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        waitForANetwork(harness)
        let hostID = action == .lock ? harness.bookID : harness.studioID

        _ = await harness.store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: action, source: .appIntent)
        )

        #expect(harness.store.failoverStatus == Self.waitingForNetwork)
    }

    @Test(
        "Of two quick Sleeps, one that reaches the Mac ends the reconnect [control:two-quick-sleeps]",
        arguments: [0, 1]
    )
    func oneOfTwoSleepsEndsTheReconnect(firstToEnd: Int) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let gates = [LifecycleGate(), LifecycleGate()]
        let answers = [PowerActionStatus.refusedNotReady, .done]
        let calls = Mutex(0)
        store.shortPowerQUICSenderOverride = { request, _, _ in
            let call = calls.withLock { count in
                defer { count += 1 }
                return count
            }
            await gates[call].enterAndWait()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: answers[call])
        }
        waitForANetwork(harness)
        let sleeps = [Task { await harness.sleepBook() }, Task { await harness.sleepBook() }]
        for gate in gates {
            await gate.waitUntilEntered()
        }
        await findANetwork(store)

        await gates[firstToEnd].release()
        try await waitUntilFailoverCondition {
            store.quickSleepHolds[harness.book.publicKeyHex]?.runningCount != 2
        }
        await store.failoverTask?.value
        await gates[1 - firstToEnd].release()
        for sleep in sleeps {
            _ = await sleep.value
        }
        await store.failoverTask?.value

        #expect(store.failoverStatus == .idle)
        #expect(harness.effects.entries.isEmpty)
        #expect(store.quickSleepHolds.isEmpty)
        #expect(store.endedSession?.end == .macSlept)
    }

    @Test(
        "A Session that drops during a quick Sleep waits for the answer of the Mac [control:drop-during-quick-sleep]",
        arguments: [PowerActionStatus.done, .refusedViewOnly],
        [true, false]
    )
    func droppedSessionWaitsForTheAnswer(answer: PowerActionStatus, closesFirst: Bool) async throws {
        let closing = LifecycleGate()
        let transport = try GatedCloseSessionTransport(hostName: "MacBook Pro", closeGate: closing)
        let harness = try await PlanHarness.make(mode: .selfBuilt, transport: transport)
        let store = harness.store
        try await store.connect(to: harness.book)
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        let answering = answerSleep(with: answer, on: store)
        let sleeping = Task { await harness.sleepBook() }
        await answering.waitUntilEntered()
        let token = store.activeSessionToken
        let drop = Task {
            await store.tearDownDroppedSession(end: .networkFailed, token: token, allowAutoFailover: true)
        }
        await closing.waitUntilEntered()

        if closesFirst {
            await closing.release()
            await drop.value
            await store.failoverTask?.value
            #expect(harness.effects.entries.isEmpty)
            await answering.release()
            _ = await sleeping.value
        } else {
            await answering.release()
            _ = await sleeping.value
            await closing.release()
            await drop.value
        }
        await store.failoverTask?.value

        #expect(harness.effects.entries == (answer == .done ? [] : ["probe 192.168.1.21"]))
        #expect((store.endedSession?.end == .macSlept) == (answer == .done))
    }

    @Test(
        "A reconnect that ends during a refused quick Sleep stays ended [control:ended-reconnect-stays-ended]",
        arguments: EndOfReconnect.allCases
    )
    func endedReconnectStaysEnded(_ end: EndOfReconnect) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let gate = answerSleep(with: .refusedNotReady, on: store)
        waitForANetwork(harness)
        if end == .backgroundAfterAnUpdate {
            store.pendingHostUpdateReconnect = PendingHostUpdateReconnect(targetVersion: nil)
        }
        let sleeping = Task { await harness.sleepBook() }
        await gate.waitUntilEntered()

        switch end {
        case .removedMac:
            await store.removeHost(harness.book)
        case .backgroundAfterAnUpdate:
            await store.handleScenePhaseChange(.background)
        case .person:
            store.cancelFailover()
        }
        await gate.release()
        _ = await sleeping.value
        await findANetwork(store)

        #expect(store.failoverStatus == .idle)
        #expect(store.failoverTargetHost == nil)
        #expect(harness.effects.entries.isEmpty)
    }

    enum EndOfReconnect: CaseIterable {
        case removedMac
        case backgroundAfterAnUpdate
        case person
    }

    private static let waitingForNetwork = FailoverStatus.waitingForNetwork(hostName: "MacBook Pro")

    private func waitForANetwork(_ harness: PlanHarness) {
        harness.store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
        harness.store.beginAutomaticFailover(for: harness.book)
        #expect(harness.store.failoverStatus == Self.waitingForNetwork)
    }

    private func findANetwork(_ store: WorkspaceStore) async {
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await store.failoverTask?.value
    }

    private func answerSleep(with status: PowerActionStatus, on store: WorkspaceStore) -> LifecycleGate {
        let gate = LifecycleGate()
        store.shortPowerQUICSenderOverride = { request, _, _ in
            await gate.enterAndWait()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: status)
        }
        return gate
    }
}
