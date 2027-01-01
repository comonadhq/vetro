import CoreProtocol
import Foundation
import NetworkAdapters
import Observation
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@Suite("An Ended Session at the Edges", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientSessionEndEdgeTests {
    private static let noAnswerInTime = SessionEnd(.unreachable(.timedOut))

    @Test("An end that the phone finds itself also has one step [control:client-end-own-causes]")
    func endsThatThePhoneFindsItself() {
        let ends: [SessionEnd] = [.macAppUpdates, .updateNotFinished, .signInNeeded, .deviceDataUnavailable]

        #expect(ends.map { end in end.title(macName: "Studio Mac").map { String(localized: $0) } } == [
            "Vetro restarts on Studio Mac for an update.",
            "Vetro on Studio Mac did not return after the update.",
            nil,
            nil
        ])
        #expect(ends.map { String(localized: $0.nextStep(wake: .atTheMac)) } == [
            "Connect again in a minute.",
            "Connect again. The Mac can need more time.",
            "Cloudflare needs a sign-in. Sign in to open this Mac.",
            "This device could not read its saved data. Unlock it, then try again."
        ])
        #expect(ends.map { $0.action(wake: .atTheMac) } == [.connect, .connect, .signInToCloudflare, .connect])
        let others: [SessionEnd] = [.macSlept, .macAppClosed, .sharingOff, .accessRefused]
        #expect((ends + others).allSatisfy { UIImage(systemName: $0.systemImage) != nil })
    }

    @Test("Connect Again shows only where a new try can work [control:client-end-retry]")
    func connectAgainShowsWhereItCanWork() {
        let ends = RouteDiagnosticStatus.samples(detail: "raw").filter { status in
            SessionEnd(status).action(wake: .fromHere) != .connect
        }

        #expect(ends == [
            .authFailed(.hostRejectedClientKey),
            .authFailed(.hostIdentityMismatch),
            .authFailed(.cloudflareAccessSignInRequired),
            .authFailed(.cloudflareAccessDenied),
            .peerDeniedByHost(detail: "raw"),
            .unreachable(.quickTunnelExpired)
        ])
    }

    @Test("Wake shows only where it can work [control:client-end-wake]")
    func wakeShowsWhereItWorks() async throws {
        let harness = try await SessionEndHarness.make()
        let noAddress = SessionEndHarness.makeHost(name: "No Address", wakeMACAddresses: [])
        let onlyTunnel = SessionEndHarness.makeHost(name: "Only Tunnel", endpoint: "cf://mac.example.com")
        try await harness.pairAnother(noAddress)
        try await harness.pairAnother(onlyTunnel)
        await harness.disconnect()
        let store = harness.store
        let ended = slept(harness.host)

        let atHome = store.wakeReach(of: ended)
        store.wakeHasLocalNetworkOverride = { false }
        let onCellular = store.wakeReach(of: ended)
        store.wakeHasLocalNetworkOverride = { true }
        store.wakeEntitlementStatusProvider = { .missing }
        let withoutPermission = store.wakeReach(of: ended)
        store.wakeEntitlementStatusProvider = { .granted }

        #expect([atHome, onCellular, withoutPermission] == [.fromHere, .onTheSameNetwork, .atTheMac])
        #expect([noAddress, onlyTunnel, SessionEndHarness.makeHost()].map { store.wakeReach(of: slept($0)) }
            == [.atTheMac, .atTheMac, .atTheMac])
        #expect([WakeReach.fromHere, .onTheSameNetwork, .atTheMac].map { SessionEnd.macSlept.action(wake: $0) }
            == [.wake, .connect, .connect])
    }

    @Test("The Wake step follows the network of the phone [control:client-end-wake-live]")
    func wakeStepFollowsTheNetwork() async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostSleeping)))
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }
        harness.store.wakeHasLocalNetworkOverride = nil
        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        let ended = try #require(harness.store.endedSession)
        let isRedrawn = AtomicBox(false)
        let onCellular = withObservationTracking {
            harness.store.wakeReach(of: ended)
        } onChange: {
            isRedrawn.set(true)
        }

        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))

        #expect(onCellular == .onTheSameNetwork)
        #expect(isRedrawn.get())
        #expect(harness.store.wakeReach(of: ended) == .fromHere)
    }

    @Test("Wake Mac wakes the Mac of the card [control:client-end-wake-run]")
    func wakeButtonWakesThisMac() async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostSleeping)))
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }
        let ended = try #require(harness.store.endedSession)
        let broadcasts = AtomicBox(0)
        harness.store.isProtectedDataAvailable = { true }
        harness.store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])] },
            sendBroadcast: { _, _, _ in broadcasts.modify { $0 += 1 } },
            hostAddressResolver: { _ in ["192.168.1.40"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )

        await harness.store.run(.wake, for: ended)
        try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }

        #expect(broadcasts.get() > 0)
        #expect(harness.store.endedSession == nil)
        await harness.disconnect()
    }

    @Test(
        "Connect Again that fails gives the card of the new cause [control:client-end-connect-again]",
        arguments: [NetworkAdapterError.hostBusy, .requestTimedOut]
    )
    func failedConnectAgainNamesTheNewCause(failure: NetworkAdapterError) async throws {
        let harness = try await SessionEndHarness.make()
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostStopped)))
        try await waitUntilFailoverCondition { harness.store.endedSession?.end == .sharingOff }
        let ended = try #require(harness.store.endedSession)
        harness.connectFailure.set(failure)

        await harness.store.run(.connect, for: ended)
        try await waitUntilFailoverCondition { ![nil, .sharingOff].contains(harness.store.endedSession?.end) }

        #expect(harness.store.endedSession?.end == (failure == .hostBusy ? .macBusy : Self.noAnswerInTime))
        #expect(harness.store.macState(of: harness.host)
            == (failure == .hostBusy ? .known(.awake, battery: nil) : .missed(.noAnswerHere)))
        #expect(harness.store.lastErrorMessage == nil)
        #expect(!harness.store.connectionState.isConnected)
    }

    @Test("A tap on a sleeping Mac keeps the card of its sleep [control:client-end-asleep-tap]")
    func tapOnASleepingMacKeepsTheCard() async throws {
        let harness = try await SessionEndHarness.make()
        let (store, host) = (harness.store, harness.host)
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostSleeping)))
        try await waitUntilFailoverCondition { store.endedSession != nil }
        let sleptAt = store.clock() - 600
        store.firstScreen.facts[host.publicKeyHex] = MacFact(condition: .asleep, atUnixSeconds: sleptAt)

        try await harness.tapRow(failingWith: .requestTimedOut)
        #expect(store.endedSession?.end == .macSlept)
        #expect(store.firstScreen.facts[host.publicKeyHex]?.atUnixSeconds == sleptAt)
        try await harness.tapRow(failingWith: .tailscalePeerDenied("another Mac"))
        #expect(store.endedSession?.end == .macSlept)
        let refusal = NetworkAdapterError.tailscalePeerDenied("another Mac")
        #expect(store.endOfFailedConnection(refusal, to: host) == .macSlept)

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        try await harness.tapRow(failingWith: .requestTimedOut)
        #expect(store.failoverStatus == .waitingForNetwork(hostName: "Studio Mac"))
        #expect(store.endedSession == nil)
        store.stopReconnecting()
        #expect(store.endedSession?.end == .networkFailed)

        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await harness.tapRow(failingWith: .hostBusy)
        #expect(store.endedSession?.end == .macBusy)
        #expect(store.macState(of: host) == .known(.awake, battery: nil))

        store.firstScreen.facts = [:]
        try await harness.tapRow(failingWith: .tailscalePeerDenied("another Mac"))
        #expect(store.endedSession?.end == .networkFailed)
        #expect(store.macState(of: host) == .missed(.noAnswerHere))
        #expect(store.endOfFailedConnection(refusal, to: host) == SessionEnd(.peerDeniedByHost(detail: "")))
        #expect(store.macState(of: host) == .missed(.outOfReach))
    }

    @Test("A connection that fails keeps a newer state of the Mac [control:client-end-newer-state]")
    func failedConnectionKeepsANewerState() async throws {
        let harness = try await SessionEndHarness.make()
        let (store, host) = (harness.store, harness.host)
        store.firstScreen.facts[host.publicKeyHex] = MacFact(condition: .awake, atUnixSeconds: store.clock() - 60)
        store.macUnlockState.hostLockState = HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )

        try await harness.tapRow(failingWith: .requestTimedOut)

        #expect(store.endedSession?.end == Self.noAnswerInTime)
        #expect(store.macState(of: host) == .known(.locked, battery: nil))
    }

    @Test("A card goes away when its next step is done [control:client-end-card-closes]")
    func cardGoesAwayWhenItsStepIsDone() async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        let tunnel = SessionEndHarness.makeHost(name: "Tunnel Mac", endpoint: "cf://mac.example.com")
        try await harness.pairAnother(tunnel)
        await harness.disconnect()

        store.showSessionEnd(.macSlept, of: harness.host)
        store.recordWidgetHostPowerState(forHostPublicKeyHex: tunnel.publicKeyHex, powerState: .awake)
        #expect(store.endedSession?.end == .macSlept)
        store.recordWidgetHostPowerState(forHostPublicKeyHex: harness.host.publicKeyHex, powerState: .awake)
        #expect(store.endedSession == nil)

        store.showSessionEnd(.signInNeeded, of: tunnel)
        store.checkMacsAfterSignIn(to: "other.example.com")
        #expect(store.endedSession?.end == .signInNeeded)
        store.checkMacsAfterSignIn(to: "Mac.example.com")
        #expect(store.endedSession == nil)
        store.showSessionEnd(.deniedByCloudflare, of: tunnel)
        store.checkMacsAfterSignIn(to: "Mac.example.com")
        #expect(store.endedSession == nil)
    }

    @Test(
        "App Lock ends the tries and keeps the card [control:client-end-app-lock]",
        arguments: [true, false]
    )
    func appLockKeepsTheCard(hasNetwork: Bool) async throws {
        let harness = try await SessionEndHarness.make(maxCycles: 500)
        #expect(harness.lock.enableLock())
        if hasNetwork {
            harness.probeFailure.set(.requestTimedOut)
            await harness.transport.triggerDrop()
            try await waitUntilFailoverCondition { harness.store.failoverStatus.isReconnecting }
        } else {
            await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        }

        await harness.store.handleScenePhaseChange(.background)

        #expect(harness.store.failoverStatus == .idle)
        #expect(harness.store.endedSession?.end == .networkFailed)
        #expect(harness.store.endedSession?.hostPublicKeyHex == harness.host.publicKeyHex)
    }

    @Test("A Mac that updates and does not return says so [control:client-end-update]", arguments: [true, false])
    func updateThatDoesNotReturn(leavesTheApp: Bool) async throws {
        let harness = try await SessionEndHarness.make(maxCycles: leavesTheApp ? 500 : 2)
        harness.probeFailure.set(.requestTimedOut)
        try await harness.transport.enqueueInbound(.control(.revokeSession(reason: .hostUpdating)))
        try await waitUntilFailoverCondition { harness.store.failoverStatus.isReconnecting }
        if leavesTheApp {
            await harness.store.handleScenePhaseChange(.background)
        }
        try await waitUntilFailoverCondition { harness.store.endedSession != nil }

        #expect(harness.store.endedSession?.end == (leavesTheApp ? .macAppUpdates : .updateNotFinished))
        #expect(harness.store.lastErrorMessage == nil)
    }

    @Test("With the network card, each row is short [control:client-end-network-rows]")
    func rowsAreShortWithTheNetworkCard() async throws {
        let harness = try await SessionEndHarness.make()
        let lobby = WorkspaceLobbyView(
            store: harness.store,
            isPad: false,
            query: .constant(""),
            onOpenSettings: {},
            onOpenPairing: { _ in },
            onOpenTailnetSignIn: { _ in },
            onOpenHome: { _ in }
        )
        func shownText() async throws -> String {
            try await recognizeRenderedLines(in: lobby).map(\.text).joined(separator: "\n")
        }

        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        let withCard = try await shownText()
        #expect(withCard.contains("No Network"), "\(withCard)")

        harness.store.stopReconnecting()
        let withoutCard = try await shownText()
        #expect(!withoutCard.contains("No Network"), "\(withoutCard)")
        #expect(withoutCard.contains("This device has no network"), "\(withoutCard)")
    }

    @Test("The card shows both sentences at the largest text size [control:client-end-largest-text]")
    func cardShowsBothSentencesAtTheLargestSize() async throws {
        let harness = try await SessionEndHarness.make()
        await harness.store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))

        let text = try await recognizeRenderedLines(
            in: ReconnectionCardView(store: harness.store).environment(\.dynamicTypeSize, .accessibility5)
        ).map(\.text).joined(separator: " ")

        #expect(text.contains("no network"), "\(text)")
        #expect(text.contains("returns"), "\(text)")
        #expect(text.contains("Cancel"), "\(text)")
        harness.store.stopReconnecting()
    }

    private func slept(_ host: PairedHostRecord) -> EndedSession {
        EndedSession(end: .macSlept, macName: host.hostName, hostPublicKeyHex: host.publicKeyHex)
    }
}
