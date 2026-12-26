import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
@testable import VetroClient

@MainActor
@Suite("Vetro starts before the App Store answers", .serialized)
struct PlanWaitTests {
    @Test("A slow App Store holds only what needs the plan [control:start-before-plan]")
    func slowAppStoreHoldsOnlyWhatNeedsThePlan() async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let network = ScriptedNetworkPathMonitor()
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let phone = try await SessionPhone.start(hasPlan: false, reconnects: true, doubles: SessionPhoneDoubles(
            billing: billing,
            network: network,
            clientTailnet: makeTestClientTailnet(driver: driver)
        ))
        let store = phone.store
        store.isRemoteAccessOn = true
        store.tailnetSettings.setHasStoredSignIn(true)
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: phone.studio)

        network.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await phone.wait("the network") { store.lastNetworkPathSnapshot != nil }
        try await phone.wait("the Tailscale node") { await driver.openNodeSockets == 1 }
        #expect(store.widgetSnapshotStore.loadRecovering().hosts.count == 2)
        await store.checkMacs()
        #expect(store.macState(of: phone.laptop) == .known(.awake, battery: nil))
        #expect(store.functionFacts.hasPlan)
        #expect(store.planDetails == .unanswered)
        #expect(phone.shelf.last == nil)

        await launch.answer()
        try await phone.wait("the Mac of the start") { store.connectionState.isConnected }
        #expect(phone.shelf.count == 1)
        await phone.stop()
    }

    @Test("A long check of the plan has one sentence [control:start-plan-wait]", arguments: PlanWaiter.allCases)
    func longCheckHasOneSentence(waiter: PlanWaiter) async throws {
        let billing = HeldAnswerStoreKitClient()
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        #expect(store.planWait.patience == .seconds(3))
        store.planWait.patience = .milliseconds(20)
        store.wakeEntitlementStatusProvider = { .granted }
        let launch = try await Self.heldLaunch(
            of: phone,
            billing: billing,
            opens: waiter == .start ? phone.studio : nil
        )
        switch waiter {
        case .nobody, .start, .wake:
            break
        case .tap:
            store.openMac(phone.studio)
        case .widget:
            _ = store.submitSurfaceLaunchNonBlocking(target: .host(phone.studio.stableID), source: .widgetURL)
        }
        let wake = waiter == .wake ? Task { await store.wakeHost(phone.studio) } : nil
        try await phone.wait("the wake") { (store.pendingWakeAttempt != nil) == (waiter == .wake) }
        if waiter == .tap || waiter == .widget {
            try await phone.wait("the connection") { store.pendingConnectAttempt != nil }
        }
        try await phone.wait("the long check") { store.planWait.isLong }
        #expect(store.isWaitingForPlan == (waiter != .nobody))
        if waiter == .start {
            let page = VStack { FirstScreenNotices(store: store) }
            let shown = try await recognizeRenderedLines(in: page, style: .light).map(\.text).joined(separator: " ")
            #expect(shown.contains("The App Store checks your plan."), "\(shown)")
        }

        if waiter == .tap {
            let sheet = ConnectionCheckSheetView(store: store, host: phone.studio)
            let shown = try await recognizeRenderedLines(in: sheet, style: .light).map(\.text).joined(separator: " ")
            #expect(shown.contains("The App Store checks your plan."), "\(shown)")
        }

        await launch.answer()
        _ = await wake?.value
        try await phone.wait("the end of the check") { !store.planWait.isLong }
        #expect(!store.isWaitingForPlan)
        #expect(!store.functionFacts.hasPlan)
        #expect(store.planDetails == .none)

        let laterGate = billing.holdAnswers()
        let later = Task { await store.refreshEntitlement() }
        try await phone.wait("a later long check") { store.planWait.isLong }
        #expect(!store.isWaitingForPlan)
        await laterGate.release()
        await later.value
        await phone.stop()
    }

    @Test("A widget of a group does not wait for the plan [control:start-plan-group]", arguments: [true, false])
    func groupWidgetDoesNotWait(hasMacs: Bool) async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        let group = try #require(await store.createDeviceGroup(named: "Work"))
        for mac in hasMacs ? [phone.studio, phone.laptop] : [] {
            await store.assignHost(mac, toGroupID: group.id)
        }
        let groupID = try #require(UUID(uuidString: group.id))
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: phone.studio)

        _ = store.submitSurfaceLaunchNonBlocking(target: .group(groupID), source: .widgetURL)
        try await phone.wait("the group") {
            hasMacs ? store.selectedGroupID == group.id : store.lastErrorMessage != nil
        }

        await launch.answer()
        #expect(store.surfaceLaunchCoordinator.state.nextSequence == 2)
        #expect(store.surfaceLaunchCoordinator.pendingRequest == nil)
        #expect(store.inFlightSurfaceLaunchToken == nil)
        #expect(phone.shelf.last == nil)
    }

    @Test("A tap wins over an older widget that waits for the plan [control:start-plan-newer-tap]")
    func tapWinsOverAnOlderWidget() async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        _ = store.submitSurfaceLaunchNonBlocking(target: .host(phone.laptop.stableID), source: .widgetURL)
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: nil)
        try await phone.wait("the widget") {
            store.pendingConnectAttempt?.hostPublicKeyHex == phone.laptop.publicKeyHex
        }

        store.openMac(phone.studio)
        try await phone.wait("the tap") { store.pendingConnectAttempt?.hostPublicKeyHex == phone.studio.publicKeyHex }
        await launch.answer()
        try await phone.wait("the Mac of the tap") { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == phone.studio.publicKeyHex)
        #expect(phone.shelf.count == 1)
        await phone.stop()
    }

    @Test("A cancelled Face ID ends the start, also before the answer [control:start-plan-face-id]")
    func cancelledFaceIDEndsTheStart() async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let doubles = SessionPhoneDoubles(billing: billing, faceID: FirstCancelledFaceID())
        let phone = try await SessionPhone.start(isLocked: true, hasPlan: false, doubles: doubles)
        let store = phone.store
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: phone.studio)

        #expect(await !store.unlockWithFaceID())
        await launch.answer()
        #expect(await store.unlockWithFaceID())
        #expect(store.surfaceLaunchCoordinator.state.nextSequence == 1)
        #expect(phone.shelf.last == nil)
    }

    @Test("A wake uses up the start, also when the person cancels it [control:start-plan-wake]")
    func cancelledWakeEndsTheStart() async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        store.wakeEntitlementStatusProvider = { .granted }
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: phone.studio)

        let wake = Task { await store.wakeHost(phone.laptop) }
        try await phone.wait("the wake") { store.pendingWakeAttempt != nil }
        store.cancelPendingWake()
        await launch.answer()
        _ = await wake.value
        #expect(store.surfaceLaunchCoordinator.state.nextSequence == 1)
        #expect(phone.shelf.last == nil)
    }

    @Test("A Session before the first answer leaves no mark after its end [control:start-plan-mark]")
    func sessionBeforeTheAnswerLeavesNoMark() async throws {
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(yearlyPlanIDs)
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        let launch = try await Self.heldLaunch(of: phone, billing: billing, opens: nil)
        billing.answerAtOnce()
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        await store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == phone.studio.publicKeyHex)

        await store.handleScenePhaseChange(.active)
        await store.disconnect(reason: "user disconnected")
        await store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == nil)
        await launch.answer()
    }

    private static func heldLaunch(
        of phone: SessionPhone,
        billing: HeldAnswerStoreKitClient,
        opens mac: PairedHostRecord?
    ) async throws -> HeldLaunch {
        let store = phone.store
        store.changeStart { $0.open = mac.map { .mac(publicKeyHex: $0.publicKeyHex) } ?? .list }
        let gate = billing.holdAnswers()
        let launch = HeldLaunch(gate: gate, task: Task { await store.startDiscoveryAndLoad() })
        await gate.waitUntilEntered()
        return launch
    }
}

enum PlanWaiter: CaseIterable, Sendable {
    case nobody
    case start
    case tap
    case widget
    case wake
}

private struct HeldLaunch {
    let gate: LifecycleGate
    let task: Task<Void, Never>

    func answer() async {
        await gate.release()
        await task.value
    }
}

private final class FirstCancelledFaceID: BiometricAuthPort {
    private let hasAsked = Mutex(false)

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        hasAsked.withLock { asked in
            defer { asked = true }
            return asked ? .authenticated : .cancelled
        }
    }
}

private extension PairedHostRecord {
    var stableID: UUID {
        WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
    }
}
