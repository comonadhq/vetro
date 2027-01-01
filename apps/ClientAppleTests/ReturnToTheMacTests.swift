import CoreGraphics
import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("The way back to a Mac", .timeLimit(.minutes(1)))
struct ReturnToTheMacTests {
    private static let split = ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
    private static let noNetwork = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
    private static let wifi = NetworkPathSnapshot(isSatisfied: true, kind: .wifi)

    @Test("A Mac that waited for the network opens with its own view, zoom and keys [control:return-own-setup]")
    func waitingMacBringsItsOwnSetup() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        let setup = ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
        ScreenSetupPreference.save(setup, hostKey: phone.laptop.publicKeyHex, to: phone.defaults)
        store.openMac(phone.studio)
        try await phone.wait("the first Mac") { store.isInSession(with: phone.studio) }
        store.applyScreenSetup(Self.split)
        store.saveScreenSetup()
        store.cursorState.setZoomScale(3)
        let own = OwnShortcut(name: "Jump", keyStroke: ShortcutKeyStroke(scancode: 0x7E, modifiers: [.command]))
        store.saveOwnShortcut(own, replacing: nil, in: .otherApps)
        await store.disconnect(reason: "test")

        store.productivity.returnMac = phone.studio
        try await openAfterTheWait(phone.laptop, on: phone)

        #expect(store.screenSetup == setup)
        #expect(store.cursorState.zoomScale == 1)
        #expect(store.shownShortcutKeys.first != .own(own))
        #expect(store.productivity.returnMac == nil)
        await phone.stop()
    }

    @Test("A Mac that the person opens again starts a new Session, also after a wait [control:return-new-session]")
    func sameMacStartsANewSession() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.start.choices.setup = StartSetup(view: .split)
        store.openMac(phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        store.touchAndToolbar.hasEndedPractice = true
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.saveScreenSetup()
        await store.disconnect(reason: "user disconnected")
        store.practiceAgain()

        try await openAfterTheWait(phone.studio, on: phone)
        #expect(store.screenSetup.view == .split)
        #expect(store.touchAndToolbar.practice != nil)
        await phone.stop()
    }

    @Test("A function that the person chose with no network opens after the wait [control:return-wanted-place]")
    func chosenFunctionOpensAfterTheWait() async throws {
        let harness = try await SessionEndHarness.make()
        let store = harness.store
        await harness.disconnect()
        await store.handleNetworkPathChange(Self.noNetwork)
        harness.connectFailure.set(.requestTimedOut)
        store.openMac(harness.host, at: .function(.trackingSpeed))
        try await waitUntilFailoverCondition { store.failoverStatus.isWaitingForNetwork }

        harness.connectFailure.set(nil)
        await store.handleNetworkPathChange(Self.wifi)
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        try await waitUntilFailoverCondition { store.firstScreen.arrived == .trackingSpeed }
        #expect(store.firstScreen.wanted == nil)
        await harness.disconnect()
    }

    @Test(
        "A drop before the end of the fit gives back Split and the keyboard [control:return-fit-view]",
        arguments: [false, true]
    )
    func dropDuringFitGivesBackTheView(isWindowOnItsWay: Bool) async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.openMac(phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        store.applyScreenSetup(Self.split)
        store.saveScreenSetup()
        store.displayFitChanged(to: DisplayFit(region: CGSize(width: 402, height: 301), isPad: false))
        let transport = try #require(phone.shelf.last)
        await transport.answerWindows([11], moves: nil)
        store.startFit(isPad: false)
        try await phone.wait("the whole picture") { store.screenSetup.view == .full }
        if isWindowOnItsWay {
            try await phone.wait("the display") { await phone.displayRequests().count == 1 }
            let request = try #require(store.displayFocusState.pendingRequestID)
            try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
                info: makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 514, height: 960),
                surfaceRevision: 2,
                requestID: request
            ))
            try await phone.wait("the window") { await transport.windowSteps.last == "one 11 on 77" }
            #expect(store.screenSetup.view == .full)
        }

        await transport.simulateDrop()
        try await phone.wait("the next Session") { phone.shelf.count == 2 && store.connectionState.isConnected }
        #expect(store.screenSetup == Self.split)
        #expect(ScreenSetupPreference.load(hostKey: phone.studio.publicKeyHex, from: phone.defaults) == Self.split)
        await phone.stop()
    }

    @Test("A short drop keeps the gamepad and lets go of each part [control:return-gamepad]", arguments: [
        false, true
    ])
    func shortDropKeepsTheGamepad(showsMyMacs: Bool) async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.openMac(phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        store.setGamepad(isOn: true)
        store.useGamepad { $0.controller = GamepadState(rightTrigger: 255) }
        #expect(!store.productivity.gamepadLook.pressed.isEmpty)

        phone.shelf.holdNext()
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the next dial") {
            if phone.shelf.count == 2 { await phone.shelf.last?.hasVisitorAtGate == true } else { false }
        }
        if showsMyMacs { store.releasePlace() }
        await phone.shelf.last?.openGate()
        try await phone.wait("the next Session") { store.connectionState.isConnected }
        #expect(store.screenSetup.hasGamepad && store.showsGamepadControls)
        #expect(store.productivity.gamepadLook.pressed.isEmpty)

        await store.disconnect(reason: "user disconnected")
        #expect(!store.screenSetup.hasGamepad)
        store.openMac(phone.studio)
        try await phone.wait("a new Session") { store.connectionState.isConnected }
        #expect(!store.screenSetup.hasGamepad)
        await phone.stop()
    }

    @Test("A new privacy level deletes the held picture and keeps the place [control:held-picture-level]")
    func newLevelDeletesTheHeldPicture() async throws {
        let harness = try await SessionEndHarness.make(closeGate: FailoverStepGate())
        let store = harness.store
        store.privacy.cover = .soft
        try await withPrivacyWindow { _ in
            try await Task.sleep(for: .milliseconds(100))
            store.holdPlace(of: harness.host, reconnects: true)
            try #require(store.heldPlace?.frost != nil)
            var next = store.privacyChoice
            next.cover = .plain
            #expect(await store.setPrivacy(next))
            #expect(store.heldPlace != nil && store.heldPlace?.frost == nil)
        }
    }

    @Test("Gamepad Settings opens also while the Mac takes no input [control:client-gamepad-sheet-block]")
    func gamepadSettingsOpenDuringABlock() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        store.setGamepad(isOn: true)
        store.handleIncomingInputBlock(.screenLocked)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store, observesHardwareInput: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            store.setGamepadSheet(isPresented: true)
            try await waitForClientCondition(timeout: .seconds(8), label: "the settings") {
                root.presentedViewController != nil
            }
            store.setGamepadSheet(isPresented: false)
        }
        store.setGamepadMoving(true)
        #expect(!store.gamepad.isMoving)
        store.handleIncomingInputBlock(nil)
        store.setGamepadMoving(true)
        #expect(store.gamepad.isMoving)
        await store.disconnect(reason: "test complete")
    }

    private func openAfterTheWait(_ mac: PairedHostRecord, on phone: SessionPhone) async throws {
        phone.store.lastNetworkPathSnapshot = Self.noNetwork
        phone.store.beginAutomaticFailover(for: mac)
        #expect(phone.store.failoverStatus.isWaitingForNetwork)
        await phone.store.handleNetworkPathChange(Self.wifi)
        try await phone.wait("the Session after the wait") { phone.store.isInSession(with: mac) }
    }
}
