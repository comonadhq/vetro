import Foundation
import Testing
@testable import VetroClient

extension StartTests {
    @Test(
        "A quick action from Control Center also ends a start that already waits [control:start-late-quick-action]",
        arguments: LateQuickAction.allCases
    )
    func lateQuickActionEndsTheStart(moment: LateQuickAction) async throws {
        let phone = try await SessionPhone.start(isLocked: moment == .behindTheLock)
        let store = phone.store
        let far = SessionPhone.mac("Far Mac", key: "c", endpoint: "ts://far-vetro.tail1a2b3.ts.net")
        try await phone.save(far)
        let mac = moment == .duringTheWait ? far : phone.studio
        store.tailnetSettings.setRemoteAccessOn(true)
        store.tailnetSettings.setHasStoredSignIn(true)
        store.changeStart { $0.open = .mac(publicKeyHex: mac.publicKeyHex) }
        store.start.routeWait = .seconds(30)
        phone.shelf.holdNext()
        await store.startDiscoveryAndLoad()
        store.tailnetNodeState = .starting
        switch moment {
        case .behindTheLock: #expect(store.surfaceLaunchCoordinator.pendingRequest?.source == .start)
        case .duringTheWait: try await phone.wait("the wait") { store.inFlightSurfaceLaunchToken != nil }
        case .duringTheDial: try await phone.wait("the dial") { await phone.shelf.last?.hasVisitorAtGate == true }
        }

        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: mac.publicKeyHex)
        async let action = store.handleOSSurfacePowerRequest(
            OSSurfacePowerRequest(hostID: hostID, action: .sleep, source: .controlCenter)
        )
        try await phone.wait("the end of the start") { store.start.isSkipped && store.pendingConnectAttempt == nil }
        store.tailnetNodeState = .signedOut(.notSignedIn)
        if moment == .behindTheLock {
            #expect(await store.unlockWithFaceID())
        }
        _ = await action
        try await phone.wait("no launch") { store.inFlightSurfaceLaunchToken == nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!store.connectionState.isConnected)
        #expect(store.pendingConnectAttempt == nil)
        #expect(phone.shelf.count == (moment == .duringTheDial ? 1 : 0))
        await phone.stop()
    }

    @Test("A Mac that never opened is not the Mac that the person left open [control:start-never-opened]")
    func macThatNeverOpenedLeavesNoMark() async throws {
        let phone = try await SessionPhone.start()
        phone.store.activeConnectedHostPublicKeyHex = phone.laptop.publicKeyHex
        phone.store.connectionState = .connecting(hostName: "MacBook Pro")
        await phone.store.handleScenePhaseChange(.inactive)
        await phone.store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == nil)
    }

    @Test("A Mac that the person put to sleep is not a Mac that they left open [control:start-after-sleep]")
    func sleepingMacLeavesNoMark() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected && store.canControlHostPower }
        await store.handleScenePhaseChange(.background)
        for (mac, mark) in [(phone.laptop, phone.studio.publicKeyHex), (phone.studio, nil)] {
            store.holdReconnect(to: mac)
            store.releaseReconnect(to: mac, after: .replyUncertain, factBefore: nil)
            #expect(StartPreference.leftOpenMac(in: phone.defaults) == mark)
        }

        store.productivity.suppressAutoFailoverForSleepToken = nil
        await store.handleScenePhaseChange(.active)
        await store.requestSleepMac()
        await store.handleScenePhaseChange(.background)
        #expect(StartPreference.leftOpenMac(in: phone.defaults) == nil)
        await phone.stop()
    }
}

enum LateQuickAction: CaseIterable {
    case behindTheLock
    case duringTheWait
    case duringTheDial
}
