import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("Another Mac inside a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MacSwitchTests {
    @Test("The old Session ends before the new dial starts [control:switch-ends-first]")
    func oldSessionEndsFirst() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", priorTransport: first)
        try await withTwoMacs([first, second]) { rig in
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(await first.closeCompleted)
            #expect(await second.connectCallCount == 1)
            #expect(await !second.startedBeforePriorCloseCompleted)
            #expect(rig.store.returnMac == nil)
            #expect(rig.store.macChoices.filter(\.isPresent).map(\.host.hostName) == ["Work Mac"])
        }
    }

    @Test("The old Mac gets each release, and the new Mac gets no input [control:switch-releases-input]")
    func oldMacGetsEachRelease() async throws {
        let first = GatedOrderTransport(pauseFirstInput: false)
        let second = GatedOrderTransport(pauseFirstInput: false)
        try await withTwoMacs([first, second]) { rig in
            try await waitForClientCondition(label: "the input") { rig.store.readyInputSurfaceRevision != nil }
            rig.store.setMouseButtonFromKey(isDown: true)
            await rig.store.sendQueueTail?.value
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            let buttons = await first.sentInputEvents.compactMap {
                if case let .pointerButton(_, isDown, _, _) = $0 { isDown } else { nil }
            }
            #expect(buttons == [true, false])
            #expect(await second.sentInputEvents.isEmpty)
            #expect(!rig.store.cursorState.isDragging)
        }
    }

    @Test("After a failure, one tap goes back to the old Mac [control:switch-fails-back]")
    func failureGivesAWayBack() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let last = try GatedCloseSessionTransport(hostName: "Home Mac")
        try await withTwoMacs([first, CountingBaseTransport(), last]) { rig in
            await rig.store.switchMac(to: rig.work)
            try await waitForClientCondition(label: "the failure") {
                rig.store.pendingConnectAttempt == nil && !rig.store.connectionState.isConnected
            }
            #expect(rig.store.returnMac?.publicKeyHex == rig.home.publicKeyHex)
            #expect(await last.connectCallCount == 0)
            let back = try #require(rig.store.returnMac)
            await rig.store.switchMac(to: back)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(rig.store.returnMac == nil)
        }
    }

    @Test("Back during the dial leaves one Session with the old Mac [control:switch-back-while-dialling]")
    func backDuringTheDial() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", pauseWelcome: true)
        let last = try GatedCloseSessionTransport(hostName: "Home Mac", priorTransport: second)
        try await withTwoMacs([first, second, last]) { rig in
            await rig.store.switchMac(to: rig.work)
            await second.waitUntilAwaitingWelcome()
            #expect(rig.store.pendingConnectAttempt?.hostName == "Work Mac")
            let back = try #require(rig.store.returnMac)
            await rig.store.switchMac(to: back)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(await second.closeCompleted)
            #expect(await !last.startedBeforePriorCloseCompleted)
            #expect(rig.store.pendingConnectAttempt == nil)
        }
    }

    @Test("End Session and the removal of the old Mac leave no way back [control:mac-return-rule]")
    func wayBackGoesAway() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        try await withTwoMacs([first, CountingBaseTransport()]) { rig in
            await rig.store.switchMac(to: rig.work)
            try await waitForClientCondition(label: "the failure") { rig.store.pendingConnectAttempt == nil }
            #expect(rig.store.returnMac?.publicKeyHex == rig.home.publicKeyHex)
            await rig.store.removeHost(rig.home)
            #expect(rig.store.returnMac == nil)
            rig.store.productivity.returnMac = rig.work
            await rig.store.disconnect(reason: "user disconnected")
            #expect(rig.store.returnMac == nil)
        }
    }

    @Test("App Lock during the dial shows nothing of the new Mac [control:switch-app-lock]")
    func appLockStopsTheSwitch() async throws {
        let lock = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        lock.enableLock()
        let gate = LifecycleGate()
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", dialGate: gate)
        try await withTwoMacs([first, second], lock: lock) { rig in
            let change = Task { await rig.store.switchMac(to: rig.work) }
            await gate.waitUntilEntered()
            await rig.store.handleScenePhaseChange(.background)
            #expect(rig.store.faceIDLockController.shouldBlockVideoFrames)
            await gate.release()
            await change.value
            #expect(!rig.store.connectionState.isConnected)
            #expect(rig.store.pendingConnectAttempt == nil)
            #expect(rig.store.videoRenderer.videoSize == .zero)
        }
    }

    @Test("A View Only Mac keeps its mode after the change [control:switch-view-only]")
    func viewOnlyMacKeepsItsMode() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", inputEnabled: false)
        try await withTwoMacs([first, second]) { rig in
            #expect(rig.store.isEffectiveInputEnabled)
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(!rig.store.isEffectiveInputEnabled)
        }
    }

    @Test("Each Mac brings its own view and its own keys [control:switch-own-setup]")
    func eachMacBringsItsOwnSetup() async throws {
        let transports = try (0 ..< 3).map { _ in try GatedCloseSessionTransport(hostName: "Mac") }
        try await withTwoMacs(transports) { rig in
            let own = OwnShortcut(name: "Jump", keyStroke: ShortcutKeyStroke(scancode: 0x7E, modifiers: [.command]))
            rig.store.saveOwnShortcut(own, replacing: nil, in: .otherApps)
            rig.store.selectScreenTool(.touch)
            let setup = rig.store.screenSetup
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(rig.store.screenSetup != setup)
            #expect(rig.store.shownShortcutKeys.first != .own(own))
            await rig.store.switchMac(to: rig.home)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(rig.store.screenSetup == setup)
            #expect(rig.store.shownShortcutKeys.first == .own(own))
        }
    }

    @Test("A different Mac starts at 1x, and the same Mac keeps its zoom [control:switch-resets-zoom]")
    func differentMacStartsWithNoZoom() async throws {
        let transports = try (0 ..< 3).map { _ in try GatedCloseSessionTransport(hostName: "Mac") }
        try await withTwoMacs(transports) { rig in
            rig.store.setZoomScale(3, centeredAt: CGPoint(x: 0.2, y: 0.8))
            await rig.store.disconnect(reason: "test")
            try await rig.store.connect(to: rig.home)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(rig.store.cursorState.zoomScale == 3)
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(rig.store.cursorState == PredictedCursorState())
        }
    }

    @Test("The connecting page names both Macs and shows no first page [control:connecting-page]")
    func connectingPageNamesBothMacs() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", pauseWelcome: true)
        try await withTwoMacs([first, second]) { rig in
            await rig.store.switchMac(to: rig.work)
            await second.waitUntilAwaitingWelcome()
            let text = try await recognizeRenderedLines(
                in: WorkspaceRootView(store: rig.store, observesHardwareInput: false), style: .light
            ).map(\.text)
            #expect(text.contains { $0.contains("Connecting to Work Mac") }, "\(text)")
            #expect(text.contains { $0.contains("Back to Home Mac") }, "\(text)")
            #expect(!text.contains { $0.contains("Vetro") }, "\(text)")
        }
    }

    @Test("A return that stops keeps the way back [control:mac-return-stays]")
    func returnThatStopsKeepsTheWayBack() async throws {
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(hostName: "Work Mac", pauseWelcome: true)
        let last = try GatedCloseSessionTransport(hostName: "Home Mac", pauseWelcome: true)
        try await withTwoMacs([first, second, last]) { rig in
            await rig.store.switchMac(to: rig.work)
            await second.waitUntilAwaitingWelcome()
            try await rig.store.switchMac(to: #require(rig.store.returnMac))
            await last.waitUntilAwaitingWelcome()
            #expect(rig.store.returnMac == nil)
            let attempt = try #require(rig.store.pendingConnectAttempt)
            await rig.store.cancelPendingConnect(token: attempt.token)
            #expect(rig.store.returnMac?.publicKeyHex == rig.home.publicKeyHex)
        }
    }

    enum Interruption: CaseIterable {
        case duringTheDial
        case beforeTheWelcome
        case background
        case appLock

        var phase: ScenePhase {
            self == .background ? .background : .inactive
        }
    }

    @Test(
        "A change that stops outside of the front gives its reason [control:switch-stops-with-reason]",
        arguments: Interruption.allCases
    )
    func changeThatStopsGivesItsReason(interruption: Interruption) async throws {
        let gate = LifecycleGate()
        let waitsForWelcome = interruption == .beforeTheWelcome
        let first = try GatedCloseSessionTransport(hostName: "Home Mac")
        let second = try GatedCloseSessionTransport(
            hostName: "Work Mac",
            dialGate: waitsForWelcome ? nil : gate,
            pauseWelcome: waitsForWelcome
        )
        let lock = FaceIDLockController(
            authPort: StubDictationBiometricPort(succeeds: true),
            preferences: InMemoryClientPreferenceBackend()
        )
        if interruption == .appLock {
            lock.enableLock()
        }
        try await withTwoMacs([first, second], lock: lock) { rig in
            let change = Task { await rig.store.switchMac(to: rig.work) }
            if waitsForWelcome {
                await second.waitUntilAwaitingWelcome()
            } else {
                await gate.waitUntilEntered()
            }
            await rig.store.handleScenePhaseChange(interruption.phase)
            await gate.release()
            await second.releaseWelcome()
            await change.value
            try await waitForClientCondition(label: "the end") { rig.store.pendingConnectAttempt == nil }
            await rig.store.handleScenePhaseChange(.active)
            #expect(rig.store.lastErrorMessage == rig.store.connectStoppedMessage("Work Mac"))
            #expect(rig.store.returnMac?.publicKeyHex == rig.home.publicKeyHex)
        }
    }

    @Test("The first page stays while the phone reads the plan [control:connecting-page-needs-plan]")
    func firstPageStaysDuringThePlanCheck() async throws {
        try await withTwoMacs([GatedCloseSessionTransport(hostName: "Home Mac")]) { rig in
            await rig.store.disconnect(reason: "test")
            rig.store.pendingConnectAttempt = PendingConnectAttempt(
                token: UUID(),
                hostPublicKeyHex: rig.work.publicKeyHex,
                hostName: "Work Mac",
                macSeenAtUnixSeconds: nil,
                way: .wifi
            )
            let page = WorkspaceRootView(store: rig.store, observesHardwareInput: false)
            let text = try await recognizeRenderedLines(in: page, style: .light).map(\.text)
            #expect(text.contains { $0.contains("Connecting to Work Mac") }, "\(text)")
            #expect(text.contains { $0.contains("Home Mac") }, "\(text)")
            rig.store.pendingConnectAttempt = nil
        }
    }

    @MainActor
    struct Rig {
        let store: WorkspaceStore
        let home: PairedHostRecord
        let work: PairedHostRecord

        func waitUntilConnected(to mac: PairedHostRecord) async throws {
            try await waitForClientCondition(label: "the Session with \(mac.hostName)") {
                store.macOfSession?.publicKeyHex == mac.publicKeyHex
            }
        }
    }

    func withTwoMacs(
        _ transports: [any ClientTransportSession],
        lock: FaceIDLockController? = nil,
        authenticator: MacUnlockBiometricAuthenticator = MacUnlockBiometricAuthenticator(),
        _ body: @MainActor (Rig) async throws -> Void
    ) async throws {
        let suite = "vetro.test.mac-switch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let next = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: TrackingDisplaySink()),
            faceIDLockController: lock,
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            transportFactory: { _ in
                transports[next.withLock { index in
                    defer { index += 1 }
                    return min(index, transports.count - 1)
                }]
            },
            networkPathMonitor: nil,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        for name in ["Home Mac", "Work Mac"] {
            try await hostStore.saveHost(PairedHostRecord(
                hostName: name,
                publicKeyHex: NoisePrivateKey().publicKey.hexString,
                endpoints: ["lan://127.0.0.1:54321"],
                pairedAtUnixSeconds: 100,
                lastConnectedAtUnixSeconds: nil,
                biometricState: authenticator.biometricState()
            ))
        }
        await store.loadPairedHosts()
        let home = try #require(store.pairedHosts.first { $0.hostName == "Home Mac" })
        let work = try #require(store.pairedHosts.first { $0.hostName == "Work Mac" })
        let rig = Rig(store: store, home: home, work: work)
        try await store.connect(to: home)
        try await rig.waitUntilConnected(to: home)
        try await body(rig)
        await store.disconnect(reason: "test complete")
    }
}
