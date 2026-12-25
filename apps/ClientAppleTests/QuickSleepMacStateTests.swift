import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("The state of a Mac after a quick Sleep", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct QuickSleepMacStateTests {
    enum OldText: CaseIterable, Sendable {
        case refusedSleep
        case lostSleep
        case lostLockOfAnotherMac
        case newerText
    }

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
        #expect(store.lastErrorMessage.map { String(localized: $0) }
            == "MacBook Pro did not confirm the sleep. Look at the Mac before you try again.")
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
            PowerActionResult(requestID: request.requestID, action: request.action, status: .failed)
        }
        #expect(await harness.sleepBook() == .failed(.hostFailed))

        await dropTheSession(of: store)
        await store.failoverTask?.value

        #expect(harness.effects.entries.contains("probe 192.168.1.21"))
        #expect(store.firstScreen.facts[harness.book.publicKeyHex]?.condition != .asleep)
    }

    @Test(
        "A Mac that refuses a quick action is awake in the row and the widget [control:refusal-ends-asleep]",
        arguments: RefusedAction.all
    )
    func refusalEndsAsleep(refused: RefusedAction) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        store.recordWidgetHostPowerState(forHostPublicKeyHex: harness.book.publicKeyHex, powerState: refused.before)
        try await waitUntilFailoverCondition { harness.savedStateOfBook == refused.before }
        answer(refused.status, on: store)

        _ = refused.action == .sleep ? await harness.sleepBook() : await harness.lock(harness.bookID)

        try #require(store.firstScreen.facts[harness.book.publicKeyHex]?.condition == MacCondition(refused.after))
        try await waitUntilFailoverCondition { harness.savedStateOfBook == refused.after }
    }

    @Test(
        "A refusal corrects a saved Asleep when Siri starts the app with no window [control:refusal-ends-saved-asleep]",
        arguments: [PowerActionKind.sleep, .lock]
    )
    func refusalWithNoWindowEndsASavedAsleep(action: PowerActionKind) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt, startsUp: false)
        let store = harness.store
        await store.syncWidgetSnapshotsSerialized()
        try store.widgetSnapshotStore.updatePowerStateSnapshot(
            hostID: harness.bookID, powerState: .asleep, nowUnixSeconds: 1400
        )
        answer(.refusedViewOnly, on: store)

        _ = action == .sleep ? await harness.sleepBook() : await harness.lock(harness.bookID)

        try await waitUntilFailoverCondition { harness.savedStateOfBook == .awake }
    }

    @Test("A Lock that fails late keeps a newer Asleep [control:late-refusal-keeps-newer-asleep]")
    func lateRefusalKeepsANewerAsleep() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let publicKeyHex = harness.book.publicKeyHex
        let lockGate = LifecycleGate()
        store.shortPowerQUICSenderOverride = { request, _, _ in
            await lockGate.enterAndWait()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .failed)
        }
        store.noteMac(publicKeyHex, is: .asleep, at: 1400)
        let locking = Task { await harness.lock(harness.bookID) }
        await lockGate.waitUntilEntered()
        store.noteMac(publicKeyHex, is: .asleep, at: 1450)

        await lockGate.release()

        #expect(await locking.value == .failed(.hostFailed))
        #expect(store.firstScreen.facts[publicKeyHex]?.condition == .asleep)
    }

    @Test("A Lock that fails after a later Sleep leaves the Mac Asleep [control:late-refusal-keeps-asleep]")
    func lateRefusalKeepsALaterSleep() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        let lockGate = LifecycleGate()
        store.shortPowerQUICSenderOverride = { request, _, _ in
            if request.action == .lock {
                await lockGate.enterAndWait()
            }
            return PowerActionResult(
                requestID: request.requestID,
                action: request.action,
                status: request.action == .lock ? .failed : .done
            )
        }
        let locking = Task { await harness.lock(harness.bookID) }
        await lockGate.waitUntilEntered()
        _ = await harness.sleepBook()

        await lockGate.release()

        #expect(await locking.value == .failed(.hostFailed))
        #expect(store.firstScreen.facts[harness.book.publicKeyHex]?.condition == .asleep)
    }

    @Test(
        "An answer inside the encryption ends Asleep, and a plain one does not [control:refused-phone-ends-asleep]",
        arguments: [PowerActionKind.sleep, .lock], AnswerOfAMac.all
    )
    func answerInsideTheEncryptionEndsAsleep(action: PowerActionKind, answer: AnswerOfAMac) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        store.recordWidgetHostPowerState(forHostPublicKeyHex: harness.book.publicKeyHex, powerState: .asleep)
        try await waitUntilFailoverCondition { harness.savedStateOfBook == .asleep }
        store.shortPowerQUICSenderOverride = { _, _, _ throws(NetworkAdapterError) in throw answer.error }

        _ = action == .sleep ? await harness.sleepBook() : await harness.lock(harness.bookID)

        let expected = answer.provesAwake ? WidgetHostPowerState.awake : .asleep
        try #require(store.firstScreen.facts[harness.book.publicKeyHex]?.condition == MacCondition(expected))
        try await waitUntilFailoverCondition { harness.savedStateOfBook == expected }
    }

    private func answer(_ status: PowerActionStatus, on store: WorkspaceStore) {
        store.shortPowerQUICSenderOverride = { request, _, _ in
            PowerActionResult(requestID: request.requestID, action: request.action, status: status)
        }
    }

    @Test("A sleep that the Mac confirmed wins over a lost answer [control:confirmed-sleep-wins]")
    func confirmedSleepWinsOverALostAnswer() async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        try await connectBook(harness)
        let answer = loseTheAnswer(on: store)
        let sleeping = Task { await harness.sleepBook() }
        await answer.waitUntilEntered()

        await store.tearDownDroppedSession(end: .macSlept, token: store.activeSessionToken, allowAutoFailover: false)
        await answer.release()

        #expect(await sleeping.value == .failed(.replyUncertain))
        #expect(store.endedSession?.end == .macSlept)
        #expect(store.lastErrorMessage == nil)
    }

    @Test(
        "A confirmed sleep ends only the old text of that Mac [control:confirmed-sleep-ends-text]",
        arguments: OldText.allCases
    )
    func confirmedSleepEndsTheOldTextOfThatMac(oldText: OldText) async throws {
        let harness = try await PlanHarness.make(mode: .selfBuilt)
        let store = harness.store
        switch oldText {
        case .refusedSleep:
            answer(.refusedViewOnly, on: store)
            #expect(await harness.sleepBook() == .failed(.hostViewOnly))
        case .lostSleep:
            await loseTheAnswer(on: store).release()
            #expect(await harness.sleepBook() == .failed(.replyUncertain))
        case .lostLockOfAnotherMac:
            await loseTheAnswer(on: store).release()
            #expect(await harness.lock(harness.studioID) == .failed(.replyUncertain))
        case .newerText:
            answer(.refusedViewOnly, on: store)
            #expect(await harness.sleepBook() == .failed(.hostViewOnly))
            store.lastErrorMessage = ConnectionProblem.network
        }
        let ends = [.refusedSleep, .lostSleep].contains(oldText)
        let text = try #require(store.lastErrorMessage)
        answer(.done, on: store)

        _ = await harness.sleepBook()

        #expect(store.lastErrorMessage == (ends ? nil : text))
        #expect(store.endedSession?.end == (ends ? .macSlept : nil))
    }

    private func connectBook(_ harness: PlanHarness) async throws {
        try await harness.store.connect(to: harness.book)
        try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
    }

    private func dropTheSession(of store: WorkspaceStore) async {
        await store.tearDownDroppedSession(
            end: .networkFailed,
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

struct AnswerOfAMac: Sendable, CustomTestStringConvertible {
    static let all = [
        Self(error: .unauthorizedPeer, provesAwake: true),
        Self(error: .peerPersistenceFailed("raw"), provesAwake: true),
        Self(error: .hostDoesNotSupportQuickPower, provesAwake: true),
        Self(error: .protocolViolation(.unsupportedProtocolVersion(9)), provesAwake: true),
        Self(error: .unverifiedHandshakeRejection(.unauthorizedPeer), provesAwake: false),
        Self(error: .noise(.authenticationFailed), provesAwake: false),
        Self(error: .requestTimedOut, provesAwake: false)
    ]

    let error: NetworkAdapterError
    let provesAwake: Bool

    var testDescription: String {
        "\(error)"
    }
}

struct RefusedAction: Sendable, CustomTestStringConvertible {
    static let all = [
        Self(action: .sleep, status: .refusedViewOnly, before: .asleep, after: .awake),
        Self(action: .sleep, status: .refusedNotReady, before: .asleep, after: .asleep),
        Self(action: .sleep, status: .failed, before: .locked, after: .locked),
        Self(action: .lock, status: .refusedNotReady, before: .asleep, after: .awake),
        Self(action: .lock, status: .failed, before: .locked, after: .locked)
    ]

    let action: PowerActionKind
    let status: PowerActionStatus
    let before: WidgetHostPowerState
    let after: WidgetHostPowerState

    var testDescription: String {
        "\(action) \(status) \(before)"
    }
}

private extension PlanHarness {
    var savedStateOfBook: WidgetHostPowerState? {
        store.widgetSnapshotStore.loadRecovering().hosts.first { $0.id == bookID }?.powerState
    }
}
