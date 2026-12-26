import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

private final class Script: Sendable {
    private struct State {
        var answers: [HostStatusAnswer] = []
        var asked = 0
        var reloads = 0
    }

    private let state = Mutex(State())

    var asked: Int {
        state.withLock { $0.asked }
    }

    var reloads: Int {
        state.withLock { $0.reloads }
    }

    func set(_ answers: [HostStatusAnswer]) {
        state.withLock { $0.answers = answers }
    }

    func next() -> HostStatusAnswer {
        state.withLock { state in
            state.asked += 1
            return state.answers.isEmpty ? .noAnswer : state.answers.removeFirst()
        }
    }

    func reload() {
        state.withLock { $0.reloads += 1 }
    }
}

@Suite("Mac Status Refresh", .timeLimit(.minutes(1)))
@MainActor
struct MacStatusRefreshTests {
    @Test("Refresh saves the answer, and the widget reloads [control:widget-refresh]")
    func refreshSavesTheAnswer() async throws {
        let phone = try await Phone(answers: [.reading(Self.reading), .noAnswer, .removedFromHost])
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        let first = phone.record.reading
        #expect(first?.diskAvailableBytes == 212)
        #expect(first?.memoryAvailableBytes == 6)
        #expect(first?.processorPermille == 120)
        #expect(first?.batteryPercent == 80)
        #expect(first?.readAtUnixSeconds == 1_800_000_000)
        let reloads = phone.script.reloads
        #expect(reloads > 0)

        await phone.store.refreshHostStatus(hostID: phone.hostID)
        #expect(phone.record.reading == first)
        #expect(phone.record.noAnswerAtUnixSeconds == 1_800_000_000)
        #expect(phone.script.reloads > reloads)

        await phone.store.refreshHostStatus(hostID: phone.hostID)
        #expect(phone.record.reading == nil)
        #expect(phone.record.refusal == .removedFromHost)
    }

    @Test("A locked iPhone and an unknown Mac send nothing and change nothing [control:widget-refresh-locked]")
    func nothingIsSent() async throws {
        let phone = try await Phone(answers: [.reading(Self.reading)])
        phone.store.isProtectedDataAvailable = { false }
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        phone.store.isProtectedDataAvailable = { true }
        await phone.store.refreshHostStatus(hostID: UUID())
        #expect(phone.script.asked == 0)
        #expect(phone.record == WidgetMacStatusRecord())
    }

    @Test("The App Lock does not stop a refresh [control:widget-refresh-app-lock]")
    func appLockDoesNotStop() async throws {
        let phone = try await Phone(isLocked: true, answers: [.reading(Self.reading)])
        #expect(phone.store.faceIDLockController.isLocked)
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        #expect(phone.record.reading != nil)
    }

    @Test("The widget has the symbol that the person selected")
    func selectedSymbolShows() async throws {
        let phone = try await Phone()
        let record = try #require(phone.store.pairedHosts.first)
        MacDeviceKind.save(.mini, for: record)
        defer { UserDefaults.standard.removeObject(forKey: MacDeviceKind.storagePrefix + record.publicKeyHex) }
        await phone.store.syncWidgetSnapshotsSerialized()
        #expect(try phone.fixture.snapshotStore.load().host(withID: phone.hostID)?.kind == .mini)
    }

    @Test("Two taps make one request")
    func twoTapsMakeOneRequest() async throws {
        let phone = try await Phone(answers: [.reading(Self.reading), .noAnswer])
        let secondTap = WakeAsyncGate()
        phone.store.hostStatusOverride = { [script = phone.script] _ in
            let answer = script.next()
            await secondTap.wait()
            return answer
        }
        let first = Task { await phone.store.refreshHostStatus(hostID: phone.hostID) }
        try await waitForClientCondition { phone.script.asked == 1 }
        let second = Task {
            Task { await secondTap.signal() }
            await phone.store.refreshHostStatus(hostID: phone.hostID)
        }
        await first.value
        await second.value
        #expect(phone.script.asked == 1)
    }

    @Test("A removed Mac leaves no numbers on the iPhone")
    func removalDeletesTheRecord() async throws {
        let phone = try await Phone(answers: [.reading(Self.reading)])
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        let record = try #require(phone.store.pairedHosts.first)
        await phone.store.removeHost(record)
        #expect(phone.record == WidgetMacStatusRecord())
    }

    @Test("The end of the Session with a removed Mac leaves no numbers on the iPhone")
    func sessionEndAfterRemovalDeletesTheRecord() async throws {
        let phone = try await Phone(answers: [.reading(Self.reading)])
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        let record = try #require(phone.store.pairedHosts.first)
        _ = try await phone.store.hostStore.removeHost(publicKeyHex: record.publicKeyHex)
        await phone.store.updateWidgetHostPowerStateSerialized(
            hostID: phone.hostID,
            powerState: .awake,
            nowUnixSeconds: 1_800_000_000
        )
        await phone.store.removeHost(record)
        #expect(phone.record == WidgetMacStatusRecord())
    }

    @Test("An answer that comes after the removal of the Mac writes nothing")
    func lateAnswerWritesNothing() async throws {
        let phone = try await Phone()
        let record = try #require(phone.store.pairedHosts.first)
        let store = phone.store
        let reading = try Self.reading
        store.hostStatusOverride = { _ in
            await store.removeHost(record)
            return .reading(reading)
        }
        await store.refreshHostStatus(hostID: phone.hostID)
        #expect(phone.record == WidgetMacStatusRecord())
    }

    @Test("Clean in the widget opens Free Up Space on that Mac after the Session starts [control:widget-clean-link]")
    func cleanOpensFreeUpSpace() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        store.productivity.requestedCleanupHostID = UUID()
        await store.openRequestedCleanup()
        #expect(store.activeCareSheet == nil)

        store.rememberRequestedCleanup(.freeUpSpace(hostID))
        await store.openRequestedCleanup()
        #expect(store.activeCareSheet == .freeUpSpace)
        #expect(store.productivity.requestedCleanupHostID == nil)
        let sent = await transport.sentControlMessages
        #expect(sent.contains { if case .cleanup(.scan) = $0 { true } else { false } })
        #expect(!sent.contains { if case .cleanup(.clean) = $0 { true } else { false } })
        await store.disconnect(reason: "test complete")
    }

    @Test("Clean with an open Session keeps its page when the other sheets close [control:widget-clean-connected]")
    func cleanInAnOpenSession() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        store.rememberRequestedCleanup(.freeUpSpace(hostID))
        await store.openRequestedCleanup()
        _ = await store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .freeUpSpace(hostID)))
        try await waitForClientCondition { store.activeCareSheet == .freeUpSpace }
        #expect(store.surfaceLaunchSheetDismissal.keepsCleanup)
        _ = await store.handleIncomingSurfaceURL(WidgetLaunchRoute.url(for: .host(hostID)))
        #expect(!store.surfaceLaunchSheetDismissal.keepsCleanup)
        await store.disconnect(reason: "test complete")
    }

    @Test("A Clean tap that started no Session opens no page in a later one [control:widget-clean-cancelled]")
    func cancelledCleanIsForgotten() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        let record = try #require(store.pairedHosts.first)
        await store.disconnect(reason: "test")
        store.rememberRequestedCleanup(.freeUpSpace(WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: record.publicKeyHex
        )))
        try? await store.connect(to: record)
        #expect(store.productivity.requestedCleanupHostID == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("In View-Only, Clean shows the reason and the next step in the Session [control:widget-clean-view-only]")
    func cleanNeedsControl() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await waitForClientCondition(timeout: .seconds(10), label: "View-Only") { !store.canControlHostCare }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            var frames = WorkspaceMeasuredFrames()
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(
                store: store,
                observesHardwareInput: false,
                onMeasuredFramesChange: { frames = $0 }
            ))
            window.makeKeyAndVisible()
            try await waitForClientCondition(timeout: .seconds(10), label: "the first banner") {
                frames.statusBannerFrame.height > 20
            }
            store.dismissInputBlockNotice()
            try await waitForClientCondition(timeout: .seconds(10), label: "no banner") {
                frames.statusBannerFrame.isEmpty
            }

            store.rememberRequestedCleanup(.freeUpSpace(hostID))
            await store.openRequestedCleanup()
            let reason = try #require(store.visibleInputBlock)
            #expect(String(localized: reason.title) == "View-Only is on.")
            #expect(String(localized: store.nextStep(for: reason)) == "Turn it off in Vetro on the Mac.")
            try await waitForClientCondition(timeout: .seconds(10), label: "the banner of the tap") {
                frames.statusBannerFrame.height > 20
            }
        }
        #expect(store.activeCareSheet == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("On a locked Mac, Clean shows the reason and opens no page [control:widget-clean-locked]")
    func cleanNeedsAnOpenMac() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        let hostID = try WidgetHostSnapshot.stableHostID(
            forPublicKeyHex: #require(store.activeConnectedHostPublicKeyHex)
        )
        store.handleIncomingInputBlock(.screenLocked)
        store.rememberRequestedCleanup(.freeUpSpace(hostID))
        await store.openRequestedCleanup()
        #expect(store.activeCareSheet == nil)
        #expect(store.visibleInputBlock == .screenLocked)
        await store.disconnect(reason: "test complete")
    }

    @Test("With no plan, a refresh sends nothing and the widget says so [control:widget-refresh-no-plan]")
    func refreshNeedsAPlan() async throws {
        let phone = try await Phone(hasPlan: false, answers: [.reading(Self.reading)])
        await phone.store.refreshHostStatus(hostID: phone.hostID)
        #expect(phone.script.asked == 0)
        #expect(phone.record.refusal == .noPlan && phone.record.reading == nil)
    }

    private static var reading: HostResourceSnapshot {
        get throws {
            try HostResourceSnapshot(
                cpuUsagePermille: 120,
                memoryUsedBytes: 18,
                memoryAvailableBytes: 6,
                memoryTotalBytes: 24,
                diskAvailableBytes: 212,
                diskTotalBytes: 1000,
                uptimeSeconds: 7,
                battery: HostBatteryState(percent: 80, isCharging: false)
            )
        }
    }

    @MainActor
    private struct Phone {
        let script = Script()
        let fixture: PowerIntentFixture

        var store: WorkspaceStore {
            fixture.store
        }

        var hostID: UUID {
            fixture.hostID
        }

        var record: WidgetMacStatusRecord {
            WidgetMacStatusStore(backend: fixture.snapshotStore.backend).record(for: hostID)
        }

        init(isLocked: Bool = false, hasPlan: Bool = true, answers: [HostStatusAnswer] = []) async throws {
            fixture = try await VetroPowerIntentsTests().makeStoreFixture(
                hostName: "Studio Mac",
                hostPublicKey: NoisePrivateKey().publicKey,
                clientStaticKey: NoisePrivateKey(),
                endpoints: ["lan://192.168.1.40:51000"],
                enableFaceIDLock: isLocked,
                hasPlan: hasPlan,
                onReload: { [script] in script.reload() }
            )
            script.set(answers)
            store.isProtectedDataAvailable = { true }
            store.hostStatusOverride = { [script] _ in script.next() }
        }
    }
}
