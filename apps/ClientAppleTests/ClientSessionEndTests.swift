import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@Suite("The Phone Says Why the Session Ended", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientSessionEndTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let reason: RevokeSessionReason
        let title: String?
        let nextStep: String
        let action: SessionEndAction?

        var testDescription: String {
            reason.label
        }
    }

    @Test("Each reason of the Mac gives one sentence and one next step [control:client-end-reasons]", arguments: [
        Row(
            reason: .hostSleeping,
            title: "Studio Mac went to sleep.",
            nextStep: "Wake it from here. This works on the network of the Mac.",
            action: .wake
        ),
        Row(
            reason: .hostQuit,
            title: "Vetro closed on Studio Mac.",
            nextStep: "Open Vetro on the Mac to connect again.",
            action: .connect
        ),
        Row(
            reason: .hostStopped,
            title: "Sharing is off on Studio Mac.",
            nextStep: "Turn it on in Vetro on the Mac.",
            action: .connect
        ),
        Row(
            reason: .peerRevoked,
            title: nil,
            nextStep: "The Mac does not know this device. Pair it again.",
            action: .scanCode
        ),
        Row(
            reason: .sessionPreempted,
            title: nil,
            nextStep: "Another device controls this Mac. Try again when it is free.",
            action: .connect
        ),
        Row(
            reason: .policyDenied,
            title: "Studio Mac refused the connection.",
            nextStep: "Check who can connect in Vetro on the Mac.",
            action: .connect
        )
    ])
    func eachReasonNamesTheCause(row: Row) async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: row.reason)))
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        let ended = try #require(harness.store.endedSession)
        let wake = harness.store.wakeReach(of: ended)
        #expect(ended.end.title(macName: ended.macName).map { String(localized: $0) } == row.title)
        #expect(String(localized: ended.end.nextStep(wake: wake)) == row.nextStep)
        #expect(ended.end.action(wake: wake) == row.action)
        #expect(harness.store.failoverStatus == .idle)
        #expect(harness.store.lastErrorMessage == nil)
    }

    @Test("A lost connection first reconnects and then names the network [control:client-end-network]")
    func silentLossNamesTheNetworkAfterTheTries() async throws {
        let closeGate = FailoverStepGate()
        let harness = try await SessionEndHarness.make(closeGate: closeGate)
        harness.probeFailure.set(.requestTimedOut)
        await harness.transport.triggerDrop()
        await closeGate.waitUntilEntered()
        let endBeforeTheTries = harness.store.endedSession
        await closeGate.release()
        try await waitUntilFailoverCondition { harness.store.failoverStatus.isReconnecting }
        let endDuringTheTries = harness.store.endedSession
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        let ended = try #require(harness.store.endedSession)
        #expect([endBeforeTheTries, endDuringTheTries] == [nil, nil])
        #expect(
            String(localized: ended.end.nextStep(wake: .atTheMac))
                == "The Mac did not answer in time. Make sure that it is awake and that Vetro is open there."
        )
        #expect(ended.end.action(wake: .atTheMac) == .connect)
        #expect(harness.store.lastErrorMessage == nil)
        #expect(!harness.store.failoverStatus.isVisible)

        harness.probeFailure.set(nil)
        await harness.store.run(.connect, for: ended)
        try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
        #expect(harness.store.endedSession == nil)
        await harness.store.disconnect(reason: "test complete")
    }

    @Test("A phone with no network says so and connects again by itself [control:client-end-offline]")
    func offlinePhoneSaysSoAndReturns() async throws {
        let harness = try await SessionEndHarness.make()
        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))

        #expect(harness.store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"))
        #expect(String(localized: harness.store.failoverStatus.titleText) == "This device has no network.")
        #expect(
            String(localized: harness.store.failoverStatus.detailText)
                == "Vetro connects to Studio Mac again when the network returns."
        )
        #expect(harness.store.endedSession == nil)

        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
        await harness.store.disconnect(reason: "test complete")
    }

    @Test("A connection that ends after the own sleep request names the sleep [control:client-end-own-sleep]")
    func lossAfterTheOwnSleepRequestNamesTheSleep() async throws {
        let harness = try await SessionEndHarness.make()
        _ = try #require(await harness.store.requestSleepMac())
        await harness.transport.triggerDrop()
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        #expect(harness.store.endedSession?.end == .macSlept)
        #expect(harness.store.failoverStatus == .idle)
        try await waitUntilFailoverCondition { harness.widgetPowerState == .asleep }
    }

    @Test("A sleep that Vetro did not start shows in the widget [control:client-end-widget]")
    func sleepReachesTheWidget() async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostSleeping)))

        try await waitUntilFailoverCondition { harness.widgetPowerState == .asleep }
        #expect(harness.store.endedSession?.end == .macSlept)
    }

    @Test("An answer that Vetro cannot read shows no internal error [control:client-end-unreadable]")
    func unreadableAnswerNamesTheUpdate() async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(WireFrame(channel: .control, payload: Data([0xFF, 0x01])))
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        let ended = try #require(harness.store.endedSession)
        #expect(ended.end == .unreadableAnswer)
        #expect(ended.end.action(wake: .atTheMac) == .connect)
        #expect(
            String(localized: ended.end.nextStep(wake: .atTheMac))
                == "The two Vetro apps do not match. Update Vetro on this device and on the Mac."
        )
        #expect(harness.store.lastErrorMessage == nil)
        #expect(harness.store.supportDetail != nil)
    }

    @Test("The first screen shows the cause, the step and the button [control:client-end-card]")
    func lobbyShowsTheCard() async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostSleeping)))
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        let lines = try await recognizeRenderedLines(in: WorkspaceLobbyView(
            store: harness.store,
            isPad: false,
            query: .constant(""),
            onOpenSettings: {},
            onOpenPairing: { _ in },
            onOpenTailnetSignIn: { _ in },
            onOpenHome: { _ in }
        )).map(\.text).joined(separator: "\n")

        #expect(lines.contains("went to sleep"), "\(lines)")
        #expect(lines.contains("Wake it from here"), "\(lines)")
        #expect(lines.contains("Wake Mac"), "\(lines)")
        #expect(lines.contains("Asleep"), "\(lines)")

        let busy = EndedSession(end: .macBusy, macName: "Work", hostPublicKeyHex: harness.host.publicKeyHex)
        let card = try await recognizeRenderedLines(in: SessionEndCardView(store: harness.store, ended: busy))
            .map(\.text).joined(separator: " ")
        #expect(card.contains("Work"), "\(card)")
        #expect(card.contains("Another device controls this Mac"), "\(card)")
        #expect(card.contains("Connect Again"), "\(card)")
    }
}
