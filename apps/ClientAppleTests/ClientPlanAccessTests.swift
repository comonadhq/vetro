import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

private let now = Date(timeIntervalSince1970: 1_800_000_000)

struct PlanRuleCase: Sendable {
    let mode: EntitlementMode
    let plan: PlanState
    let access: PlanAccess
}

@MainActor
@Suite("One plan opens each start path", .serialized, .timeLimit(.minutes(1)))
struct ClientPlanAccessTests {
    @Test("A plan is open until its end [control:client-plan-access-rule]", arguments: [
        PlanRuleCase(mode: .selfBuilt, plan: .none, access: .open),
        PlanRuleCase(mode: .selfBuilt, plan: .yearly(endsAt: .distantPast), access: .open),
        PlanRuleCase(mode: .storeKitManaged, plan: .once, access: .open),
        PlanRuleCase(mode: .storeKitManaged, plan: .yearly(endsAt: now.addingTimeInterval(1)), access: .open),
        PlanRuleCase(mode: .storeKitManaged, plan: .yearly(endsAt: now), access: .needsPlan),
        PlanRuleCase(mode: .storeKitManaged, plan: .none, access: .needsPlan)
    ])
    func planIsOpenUntilItsEnd(row: PlanRuleCase) {
        #expect(planAccess(row.mode, row.plan, at: now) == row.access)
    }

    @Test(
        "With no plan a start path starts nothing and opens the payment page [control:client-plan-access]",
        arguments: StartPath.allCases
    )
    func startPathNeedsAPlan(path: StartPath) async throws {
        let noPlan = try await PlanHarness.make()
        #expect(await noPlan.isRefused(at: path))
        #expect(noPlan.effects.entries.isEmpty)
        #expect(noPlan.store.isPlanPagePresented)
        #expect(noPlan.store.surfaceLaunchSheetDismissal.keepsPlanPage)
        #expect(noPlan.store.lastErrorMessage == nil)
        #expect(noPlan.store.pairedHosts.count == 2)

        let paid = try await PlanHarness.make(productIDs: yearlyPlanIDs)
        #expect(await !paid.isRefused(at: path))
        #expect(paid.effects.entries == path.effects)
        #expect(!paid.store.isPlanPagePresented)
        await paid.store.disconnect(reason: "test complete")
    }

    @Test("A self-build starts each path with 0 store calls [control:client-self-build-access]")
    func selfBuildStartsEachPath() async throws {
        for path in StartPath.allCases {
            let selfBuilt = try await PlanHarness.make(mode: .selfBuilt)
            #expect(await !selfBuilt.isRefused(at: path))
            #expect(selfBuilt.effects.entries == path.effects)
            #expect(selfBuilt.billing.callCount == 0)
            await selfBuilt.store.disconnect(reason: "test complete")
        }
    }

    @Test("With no plan a person pairs Macs and runs Connection Check [control:client-no-plan-pairing]")
    func pairingAndConnectionCheckNeedNoPlan() async throws {
        let harness = try await PlanHarness.make()
        let store = harness.store

        _ = try await store.pairWithQRURI(PlanHarness.code("Desk Mac", endpoint: "lan://192.168.1.30:54321"))
        let remote = try await store.pairWithQRURI(PlanHarness.code("Office Mac", endpoint: extraTailnetEndpoint))
        await store.runConnectionCheck(for: remote, timeoutSeconds: 2)

        #expect(harness.effects.entries == ["dial 192.168.1.30", "dial 100.80.0.10", "probe 100.80.0.10"])
        #expect(store.diagnosticResults.map(\.status) == [.reachable(latencyMs: 4)])
        #expect(store.pairedHosts.count == 4)
        #expect(store.connectionState == .disconnected)
        #expect(!store.isPlanPagePresented)
    }

    @Test(
        "A tap before the first answer shows its Mac, and 1 connection starts [control:client-plan-cold-start]"
    )
    func tapBeforeTheFirstAnswerWaits() async throws {
        let harness = try await PlanHarness.make(productIDs: yearlyPlanIDs, startsUp: false)
        let gate = harness.billing.holdAnswers()
        let first = Task { try await harness.store.connect(to: harness.studio) }
        await gate.waitUntilEntered()
        #expect(harness.store.pendingConnectAttempt?.hostName == "Studio Mac")
        let second = Task { try await harness.store.connect(to: harness.studio) }

        await gate.release()
        try await first.value
        await #expect(throws: ClientPairingError.busyWithAnotherConnection) { try await second.value }
        #expect(harness.effects.entries == ["dial 192.168.1.20"])
        #expect(!harness.store.isPlanPagePresented)
        await harness.store.disconnect(reason: "test complete")
    }

    @Test("The Client asks again a minute before the end of a plan, so the plan stays open during the answer")
    func clientAsksBeforeTheEnd() {
        let ends = [1, 60, 61, 120].map { nextPlanRead(before: now.addingTimeInterval($0), now: now) }
        #expect(ends.map { $0.timeIntervalSince(now) } == [1, 60, 1, 60])
    }

    @Test("A tap with no plan gets its answer while a Tailscale step runs")
    func planCheckDoesNotWaitForTailscale() async throws {
        let harness = try await PlanHarness.make()
        let gate = LifecycleGate()
        let step = harness.store.enqueueTailnetStep { _ in await gate.enterAndWait() }
        await gate.waitUntilEntered()

        await #expect(throws: ClientPairingError.needsPlan) {
            try await harness.store.connect(to: harness.studio)
        }
        await gate.release()
        await step.value
    }

    @Test("An answer with no plan leaves the code of a running pairing on the screen")
    func answerWithNoPlanKeepsAPairing() async throws {
        let transport = GatedPairingTransport(pairError: .connectionClosed)
        let harness = try await PlanHarness.make(transport: transport)
        let store = harness.store
        let pairing = Task {
            try await store.pairWithQRURI(PlanHarness.code("Desk Mac", endpoint: "lan://192.168.1.30:54321"))
        }
        await transport.waitUntilPairingPaused()

        await store.refreshEntitlement()
        #expect(store.connectionState == .pairing(provisionalSAS: nil))
        #expect(!store.isPlanPagePresented)
        await transport.resumePairing()
        await #expect(throws: ClientPairingError.self) { try await pairing.value }
    }
}

extension ClientPlanAccessTests {
    @Test("A plan that ends in the background or at its end date ends the Session", arguments: [true, false])
    func endOfThePlanEndsTheSession(isInBackground: Bool) async throws {
        let harness = try await PlanHarness.make(productIDs: yearlyPlanIDs)
        let store = harness.store
        try await store.connect(to: harness.studio)
        try await waitForClientCondition { store.connectionState.isConnected }
        #expect(store.isEffectiveInputEnabled)

        if isInBackground {
            await store.handleScenePhaseChange(.background)
            harness.billing.setVerifiedProductIDs([])
            await store.handleScenePhaseChange(.active)
        } else {
            harness.billing.setYearlyPlan(endsAt: Date().addingTimeInterval(0.5))
            await store.refreshEntitlement()
        }
        try await waitForClientCondition { store.connectionState == .disconnected }
        #expect(store.isPlanPagePresented)
        #expect(!store.isEffectiveInputEnabled)
        #expect(store.pairedHosts.count == 2)
    }

    @Test("A plan that ends before the Mac answers closes the connection, and no Session starts")
    func endOfThePlanStopsAnUnansweredConnection() async throws {
        let transport = RecordingRouteTransport()
        let harness = try await PlanHarness.make(productIDs: yearlyPlanIDs, transport: transport)
        try await harness.store.connect(to: harness.studio)
        await transport.waitUntilReceiveWaits()
        #expect(harness.store.connectionState == .connecting(hostName: "Studio Mac"))

        harness.billing.setVerifiedProductIDs([])
        await harness.store.refreshEntitlement()
        #expect(harness.store.connectionState == .disconnected)
        #expect(harness.store.operationState == .idle)
        #expect(harness.store.isPlanPagePresented)
        #expect(await transport.closeCount == 1)
    }

    @Test("A plan that ends without a network stops the reconnect")
    func endOfThePlanStopsAWaitingReconnect() async throws {
        let harness = try await PlanHarness.make(productIDs: yearlyPlanIDs)
        let store = harness.store
        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
        store.beginAutomaticFailover(for: harness.book, reason: "Wi-Fi connection lost")
        #expect(
            store.failoverStatus == .waitingForNetwork(
                hostName: "MacBook Pro",
                detail: "Waiting for network connection."
            )
        )

        harness.billing.setVerifiedProductIDs([])
        await store.refreshEntitlement()
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        await store.failoverTask?.value
        #expect(store.failoverStatus == .idle)
        #expect(store.isPlanPagePresented)
        #expect(harness.effects.entries.isEmpty)
    }

    @Test("The payment page replaces an open sheet")
    func paymentPageReplacesAnOpenSheet() async throws {
        let store = try await PlanHarness.make().store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = root
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition(label: "the first sheet") { root.presentedViewController != nil }
            let first = root.presentedViewController

            #expect(await !store.hasPlanToStart())
            try await waitForClientCondition(timeout: .seconds(8), label: "the payment page") {
                root.presentedViewController != nil && root.presentedViewController !== first
            }
            #expect(store.pairingEntry == nil)
            #expect(store.isPlanPagePresented)
        }
    }

    @Test("With no app process, Siri sends nothing and names the plan [control:client-plan-fallback]")
    func siriFallbackNeedsAPlan() async throws {
        let harness = try await PlanHarness.make()
        let effects = harness.effects
        let store = harness.store
        let bookID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: harness.book.publicKeyHex)
        let unlocked = PowerAuthorizationState(isAppLocked: false, lockGeneration: 0, isProtectedDataAvailable: true)
        let power = OSSurfacePowerCoordinator.makeLiveFallback(dependencies: FallbackPowerDependencies(
            authorizationState: { unlocked },
            hostStore: store.hostStore,
            identityStore: store.identityStore,
            authStore: store.cloudflareAuthStore,
            entitlementAdapter: store.entitlementAdapter,
            snapshotStore: store.widgetSnapshotStore,
            reloadTimelines: {},
            shortPowerSender: { action, _, _, _, _ in
                effects.append("\(action)")
                return .cancelled
            }
        ))
        let wake = OSSurfaceWakeCoordinator.makeLiveFallback(dependencies: FallbackWakeDependencies(
            authorizationState: { unlocked },
            hostStore: store.hostStore,
            identityStore: store.identityStore,
            entitlementAdapter: store.entitlementAdapter,
            snapshotStore: store.widgetSnapshotStore,
            reloadTimelines: {},
            entitlementStatus: { .granted },
            hasLocalNetwork: { true },
            wakeExecutor: { _, _ in
                effects.append("wake")
                return .failure(.timedOut)
            },
            timeoutSeconds: 1
        ))

        let sleepResult = await power.runPowerIntent(hostID: bookID, action: .sleep)
        let wakeResult = await wake.runWakeIntent(hostID: bookID)
        #expect(sleepResult == .failed(.needsPlan))
        #expect(wakeResult == .failed(.needsPlan))
        #expect(effects.entries.isEmpty)
        let sentences = [
            OSSurfacePowerDialogCopy.message(for: sleepResult, action: .sleep, hostName: "MacBook Pro"),
            OSSurfaceWakeDialogCopy.message(for: wakeResult, hostName: "MacBook Pro")
        ].map { String(localized: $0) }
        #expect(sentences == Array(
            repeating: "You need the Vetro plan for this action. Open Vetro to see the price.",
            count: 2
        ))
    }

    @Test("With no plan the Tailscale node runs in the foreground and stops in the background")
    func tailscaleNodeNeedsNoPlan() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let keychain = InMemoryClientKeychainBackend()
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            clientTailnet: makeTestClientTailnet(driver: driver),
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: true),
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()

        await store.enqueueTailnetPolicy(presence: .foreground).value
        #expect(store.planAccess == .needsPlan)
        #expect(await driver.openNodeSockets == 1)

        await store.enqueueTailnetPolicy(presence: .background).value
        #expect(await driver.openNodeSockets == 0)
    }
}
