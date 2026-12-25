import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

enum WaitEnd: CaseIterable, Sendable {
    case lockWithTap
    case lockWithWidget
    case removal
}

extension ClientPlanAccessTests {
    @Test("A slow answer with no plan does not replace a later answer with a plan")
    func slowAnswerDoesNotReplaceALaterOne() async throws {
        let harness = try await PlanHarness.make()
        let gate = harness.billing.holdAnswers()
        let tap = Task { await harness.store.hasPlanToStart() }
        await gate.waitUntilEntered()

        harness.billing.answerAtOnce()
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        await harness.store.refreshEntitlement()
        #expect(harness.store.planAccess == .open)

        await gate.release()
        #expect(await tap.value)
        #expect(harness.store.planAccess == .open)
        #expect(!harness.store.isPlanPagePresented)
    }

    @Test("A lock or a removal of the Mac during the App Store answer stops the start", arguments: WaitEnd.allCases)
    func lockOrRemovalDuringTheAnswerStopsTheStart(end: WaitEnd) async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let gate = harness.billing.holdAnswers()
        let start = Task { end == .lockWithWidget ? await harness.launchBook() : await harness.tapBook() }
        await gate.waitUntilEntered()

        if end == .removal {
            await store.removeHost(harness.book)
            await gate.release()
        } else {
            #expect(store.faceIDLockController.enableLock())
            let lock = Task { await store.handleScenePhaseChange(.background) }
            try await waitForClientCondition { store.faceIDLockController.isLocked }
            await gate.release()
            await lock.value
        }
        await start.value
        #expect(harness.effects.entries.isEmpty)
        #expect(store.pendingConnectAttempt == nil)
        #expect(store.operationState == .idle)
    }

    @Test("An older start that still waits for its answer leaves the newer Session open")
    func olderStartLeavesTheNewerSession() async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let gate = harness.billing.holdAnswers()
        let older = Task { await harness.tapBook() }
        await gate.waitUntilEntered()
        harness.billing.answerAtOnce()
        try await store.connect(to: harness.studio, replacePendingConnect: true)
        try await waitForClientCondition { store.connectionState.isConnected }

        await gate.release()
        await older.value
        #expect(harness.effects.entries == ["probe 192.168.1.20", "dial 192.168.1.20"])
        #expect(store.connectionState.isConnected)
        await store.disconnect(reason: "test complete")
    }

    @Test("An older answer with no plan does not stop a tap that still waits for its own answer")
    func olderAnswerDoesNotStopAWaitingTap() async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        let olderGate = harness.billing.holdAnswers()
        let older = Task { await store.refreshEntitlement() }
        await olderGate.waitUntilEntered()
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let tapGate = harness.billing.holdAnswers()
        let tap = Task { try await store.connect(to: harness.studio) }
        await tapGate.waitUntilEntered()

        await olderGate.release()
        await older.value
        #expect(!store.isPlanPagePresented)
        await tapGate.release()
        try await tap.value
        #expect(harness.effects.entries == ["probe 192.168.1.20", "dial 192.168.1.20"])
        await store.disconnect(reason: "test complete")
    }

    @Test("A tap during a launch from the widget replaces it, and a lock then stops the tap", arguments: [true, false])
    func tapReplacesAWaitingLaunch(locks: Bool) async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let launchGate = harness.billing.holdAnswers()
        let launch = Task { await harness.launchBook() }
        await launchGate.waitUntilEntered()
        let tapGate = harness.billing.holdAnswers()
        let tap = Task { try await store.connect(to: harness.studio, replacePendingConnect: true) }
        await tapGate.waitUntilEntered()

        if locks {
            #expect(store.faceIDLockController.enableLock())
            await store.handleScenePhaseChange(.background)
        }
        await tapGate.release()
        try await tap.value
        if !locks {
            try await waitForClientCondition { store.connectionState.isConnected }
        }
        await launchGate.release()
        await launch.value
        #expect(harness.effects.entries == (locks ? [] : ["probe 192.168.1.20", "dial 192.168.1.20"]))
        #expect(store.connectionState.isConnected == !locks)
        await store.disconnect(reason: "test complete")
    }

    @Test("After Cancel, a late answer with no plan opens no page")
    func lateRefusalOfACancelledTapOpensNoPage() async throws {
        let harness = try await PlanHarness.make()
        let gate = harness.billing.holdAnswers()
        let tap = Task { await harness.tapBook() }
        await gate.waitUntilEntered()
        let attempt = try #require(harness.store.pendingConnectAttempt)

        await harness.store.cancelPendingConnect(token: attempt.token)
        await gate.release()
        await tap.value
        #expect(!harness.store.isPlanPagePresented)
    }

    @Test("After Cancel, a new launch of the same Mac starts")
    func launchAfterCancelStarts() async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let gate = harness.billing.holdAnswers()
        let first = Task { await harness.launchBook() }
        await gate.waitUntilEntered()
        let attempt = try #require(store.pendingConnectAttempt)
        await store.cancelPendingConnect(token: attempt.token)
        let second = Task { await harness.launchBook() }
        try await waitForClientCondition { store.surfaceLaunchCoordinator.pendingRequest != nil }

        await gate.release()
        await first.value
        await second.value
        #expect(harness.effects.entries == ["dial 192.168.1.21"])
        await store.disconnect(reason: "test complete")
    }

    @Test("A cancelled reconnect does not make the answer of the App Store empty")
    func cancelledReconnectKeepsThePlan() async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let gate = harness.billing.holdAnswers()
        store.beginAutomaticFailover(for: harness.book)
        let reconnect = store.failoverTask
        await gate.waitUntilEntered()

        reconnect?.cancel()
        await gate.release()
        await reconnect?.value
        #expect(store.planAccess == .open)
        #expect(!store.isPlanPagePresented)
    }

    @Test("A newer launch during the App Store answer replaces the older one")
    func newerLaunchDuringTheAnswerWins() async throws {
        let harness = try await PlanHarness.make()
        harness.billing.setVerifiedProductIDs(yearlyPlanIDs)
        let gate = harness.billing.holdAnswers()
        let older = Task { await harness.launchBook() }
        await gate.waitUntilEntered()
        let studioID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: harness.studio.publicKeyHex)
        let newer = Task { await harness.store.handleIncomingSurfaceTarget(.host(studioID), source: .widgetURL) }
        try await waitForClientCondition { harness.store.surfaceLaunchCoordinator.pendingRequest != nil }

        await gate.release()
        await older.value
        #expect(await newer.value == .startedConnect(hostID: studioID))
        #expect(harness.effects.entries == ["probe 192.168.1.20", "dial 192.168.1.20"])
        await harness.store.disconnect(reason: "test complete")
    }

    @Test("A late answer with no plan leaves a pairing that started in the meantime on the screen")
    func lateRefusalKeepsAPairing() async throws {
        let transport = GatedPairingTransport(pairError: .connectionClosed)
        let harness = try await PlanHarness.make(transport: transport)
        let store = harness.store
        let gate = harness.billing.holdAnswers()
        let lock = Task { await harness.isRefused(at: .lock) }
        await gate.waitUntilEntered()
        let pairing = Task {
            try await store.pairWithQRURI(PlanHarness.code("Desk Mac", endpoint: "lan://192.168.1.30:54321"))
        }
        await transport.waitUntilPairingPaused()

        await gate.release()
        #expect(await lock.value)
        #expect(store.connectionState == .pairing(provisionalSAS: nil))
        #expect(!store.isPlanPagePresented)
        await transport.resumePairing()
        await #expect(throws: ClientPairingError.self) { try await pairing.value }
    }
}
