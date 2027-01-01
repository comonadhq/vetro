import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The Card of an Ended Session Goes Away", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientSessionEndCardTests {
    enum EndOfTheCard: String, CaseIterable, Sendable {
        case close
        case background
        case backgroundWithNoNetwork
        case anotherMessage
    }

    private static let noNetwork = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)

    @Test(
        "With no card on the screen, a new network opens nothing [control:client-end-card-stops]",
        arguments: EndOfTheCard.allCases
    )
    func newNetworkOpensNothingWithNoCard(end: EndOfTheCard) async throws {
        let harness = try await exhaustedHarness()
        let store = harness.store

        switch end {
        case .close: store.dismissCard()
        case .background: await store.handleScenePhaseChange(.background)
        case .backgroundWithNoNetwork:
            await store.handleNetworkPathChange(Self.noNetwork)
            await store.handleScenePhaseChange(.background)
        case .anotherMessage: store.lastErrorMessage = ConnectionProblem.network
        }
        harness.probeFailure.set(nil)
        let dials = harness.transports.get().count
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        await store.failoverTask?.value

        #expect(harness.transports.get().count == dials)
        #expect(!store.connectionState.isConnected)
        #expect(store.failoverTargetHost == nil)
        #expect(store.start.openMac == nil)
    }

    @Test(
        "Tries that end while Vetro is not active keep no Mac [control:client-end-background-tries]",
        arguments: [(ScenePhase.inactive, NetworkAdapterError.requestTimedOut), (.background, .hostBusy)]
    )
    func triesThatEndWhileAwayKeepNoMac(phase: ScenePhase, lastFailure: NetworkAdapterError) async throws {
        let gate = FailoverStepGate()
        let harness = try await SessionEndHarness.make(betweenTries: gate)
        let store = harness.store
        harness.probeFailure.set(.requestTimedOut)
        await harness.transport.triggerDrop()
        await gate.waitUntilEntered()
        await store.handleScenePhaseChange(phase)
        harness.probeFailure.set(lastFailure)
        await gate.release()
        try await waitUntilFailoverCondition { store.endedSession != nil }
        if phase == .inactive {
            await store.handleScenePhaseChange(.background)
        }
        harness.probeFailure.set(nil)
        let dials = harness.transports.get().count

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        await store.failoverTask?.value

        #expect(harness.transports.get().count == dials)
        #expect(store.failoverTargetHost == nil)
        #expect(store.start.openMac == nil)
    }

    @Test("A Mac that refuses a tap before its sleep says Asleep in the row too [control:client-end-refused-tap]")
    func refusedTapSaysAsleep() async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        await store.checkMacsAgain()
        #expect(store.macState(of: harness.host) == .known(.awake, battery: nil))
        store.firstScreen.sessionEnds = [:]
        try harness.framesBeforeWelcome.set([.control(.revokeSession(reason: .hostSleeping))])

        store.openMac(harness.host)
        try await waitUntilFailoverCondition { store.endedSession != nil }
        await store.checkMacs()

        #expect(store.endedSession?.end == .macSlept)
        #expect(store.firstScreen.facts[harness.host.publicKeyHex]?.condition == .asleep)
        #expect(store.firstScreen.sessionEnds.isEmpty)
    }

    @Test("A Session that returns while Vetro is not active counts as left open [control:start-returns-while-away]")
    func sessionThatReturnsWhileAwayCounts() async throws {
        let harness = try await exhaustedHarness()
        let store = harness.store
        await store.handleScenePhaseChange(.inactive)
        harness.probeFailure.set(nil)

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }

        #expect(store.start.openMac == harness.host.publicKeyHex)
        await harness.disconnect()
    }

    @Test(
        "With the card on the screen, a new network tries again [control:client-end-card-tries]",
        arguments: [false, true]
    )
    func newNetworkTriesAgainWithTheCard(losesNetworkFirst: Bool) async throws {
        let harness = try await exhaustedHarness()
        let store = harness.store
        if losesNetworkFirst {
            await store.handleNetworkPathChange(Self.noNetwork)
        }
        #expect(store.endedSession != nil)
        harness.probeFailure.set(nil)

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }

        #expect(store.endedSession == nil)
        await harness.disconnect()
    }

    @Test("A Mac that answers a check takes the card away [control:client-end-card-answer]", arguments: [
        (SessionEnd.networkFailed, true),
        (.updateNotFinished, true),
        (.sharingOff, true),
        (.macBusy, false),
        (.accessRemoved, false),
        (.accessRefused, false)
    ])
    func answerTakesTheCardAway(end: SessionEnd, goesAway: Bool) async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        store.firstScreen.facts = [:]
        store.showSessionEnd(end, of: harness.host)

        await store.checkMacsAgain()

        #expect(store.macState(of: harness.host) == .known(.awake, battery: nil))
        #expect((store.endedSession == nil) == goesAway)
        #expect(end.isOverWhenTheMacAnswers == goesAway)
        let hasRefused = end == .accessRemoved || end == .accessRefused
        #expect(store.firstScreen.refusals.contains(harness.host.publicKeyHex) == hasRefused)
    }

    @Test("When the network returns, no row says that it is missing [control:client-end-network-returns]")
    func rowForgetsTheLostNetwork() async throws {
        let harness = try await exhaustedHarness()
        let store = harness.store
        await store.handleNetworkPathChange(Self.noNetwork)
        await store.checkMacs()
        #expect(store.macState(of: harness.host) == .missed(.noNetwork))
        harness.probeFailure.set(nil)

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))

        #expect(store.connectionState.isReconnecting)
        #expect(store.macState(of: harness.host) == .checking)
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        await harness.disconnect()
    }

    @Test("A tap with no network waits, and the next network starts one try [control:client-end-offline-tap]")
    func tapWithNoNetworkWaits() async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)

        try await harness.tapRow(failingWith: .requestTimedOut)

        #expect(store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"))
        #expect(store.notices(onPageOf: nil) == [.reconnection])
        #expect(store.endedSession == nil && store.lastErrorMessage == nil)
        #expect(store.supportDetail != nil)

        harness.connectFailure.set(nil)
        let dials = harness.transports.get().count
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(harness.transports.get().count == dials + 1)
        await harness.disconnect()
    }

    @Test(
        "A network that returns while the failed dial closes still gives one try [control:client-end-network-at-close]",
        arguments: [ScenePhase.active, .inactive]
    )
    func networkThatReturnsAtTheCloseCounts(phase: ScenePhase) async throws {
        let closing = FailoverStepGate()
        let harness = try await SessionEndHarness.make(failedCloseGate: closing)
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        harness.connectFailure.set(.requestTimedOut)
        store.openMac(harness.host)
        await closing.waitUntilEntered()
        await store.handleScenePhaseChange(phase)
        harness.connectFailure.set(nil)
        let dials = harness.transports.get().count

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await closing.release()
        try await waitUntilFailoverCondition { store.operationState == .idle }
        try #require(store.endedSession == nil)
        if phase == .inactive {
            #expect(store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"))
            #expect(harness.transports.get().count == dials)
            await store.handleScenePhaseChange(.active)
        }
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(harness.transports.get().count == dials + 1)
        await harness.disconnect()
    }

    @Test("A network that returns while the phone still dials gives one more try [control:client-end-network-in-dial]")
    func networkThatReturnsDuringTheDialCounts() async throws {
        let dialing = FailoverStepGate()
        let harness = try await SessionEndHarness.make(failedDialGate: dialing)
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        harness.connectFailure.set(.requestTimedOut)
        store.openMac(harness.host)
        await dialing.waitUntilEntered()
        harness.connectFailure.set(nil)
        let dials = harness.transports.get().count

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await dialing.release()
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(store.endedSession == nil && harness.transports.get().count == dials + 1)
        await harness.disconnect()
    }

    @Test("A Mac that refuses a dial from before the network keeps its reason [control:client-end-refused-in-dial]")
    func refusalDuringTheDialIsTheEnd() async throws {
        let dialing = FailoverStepGate()
        let harness = try await SessionEndHarness.make(failedDialGate: dialing)
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        harness.connectFailure.set(.unauthorizedPeer)
        store.openMac(harness.host)
        await dialing.waitUntilEntered()
        let dials = harness.transports.get().count

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await dialing.release()
        try await waitUntilFailoverCondition { store.endedSession != nil }
        #expect(store.endedSession?.end == .accessRemoved)
        #expect(store.failoverStatus == .idle && harness.transports.get().count == dials)
    }

    @Test(
        "A first connection waits for the person, and its Mac is not left open [control:start-first-dial-waits]",
        arguments: [ScenePhase.inactive, .background]
    )
    func firstDialWaitsForThePerson(phase: ScenePhase) async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        try await harness.tapRow(failingWith: .requestTimedOut)
        harness.connectFailure.set(nil)
        let dials = harness.transports.get().count

        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(phase)
        #expect(store.start.openMac == nil)
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await store.failoverTask?.value
        #expect(harness.transports.get().count == dials)
        #expect(store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"))
        #expect(store.start.openMac == nil)

        await store.handleScenePhaseChange(.active)
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(harness.transports.get().count == dials + 1)
        await harness.disconnect()
    }

    @Test("A first connection that runs ends in the background, and its card stays [control:start-first-dial-ends]")
    func firstDialEndsInTheBackground() async throws {
        let gate = FailoverStepGate()
        let harness = try await SessionEndHarness.make(betweenTries: gate)
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        try await harness.tapRow(failingWith: .requestTimedOut)
        harness.probeFailure.set(.requestTimedOut)
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await gate.waitUntilEntered()
        let tries = store.failoverTask

        await store.handleScenePhaseChange(.background)
        #expect(store.failoverStatus == .idle && store.failoverTargetHost == nil)
        #expect(store.endedSession?.end == .networkFailed)
        #expect(store.start.openMac == nil)

        harness.probeFailure.set(nil)
        harness.connectFailure.set(nil)
        await gate.release()
        await tries?.value
        #expect(!store.connectionState.isConnected)
    }

    @Test("A first connection that opens under Control Center is the open Mac [control:start-first-dial-opens]")
    func firstDialOpensWhileInactive() async throws {
        let gate = FailoverStepGate()
        let harness = try await SessionEndHarness.make(betweenTries: gate)
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        try await harness.tapRow(failingWith: .requestTimedOut)
        harness.probeFailure.set(.requestTimedOut)
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await gate.waitUntilEntered()

        await store.handleScenePhaseChange(.inactive)
        #expect(store.start.openMac == nil)
        harness.probeFailure.set(nil)
        harness.connectFailure.set(nil)
        await gate.release()
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        await store.handleScenePhaseChange(.background)
        #expect(store.start.openMac == harness.host.publicKeyHex)
        await harness.disconnect()
    }

    private func exhaustedHarness() async throws -> SessionEndHarness {
        let harness = try await SessionEndHarness.make()
        harness.probeFailure.set(.requestTimedOut)
        await harness.transport.triggerDrop()
        try await waitUntilFailoverCondition { harness.store.failoverStatus == .exhausted }
        #expect(harness.store.endedSession != nil)
        return harness
    }
}
