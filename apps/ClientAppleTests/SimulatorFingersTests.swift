import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Simulator Fingers on the Phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct SimulatorFingersTests {
    @Test("The mode works only while the Simulator is in front, and it comes back with it [control:client-sim-front]")
    func frontAppDecides() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        #expect(!store.usesSimulatorFingers)
        for (state, isUsed) in [
            (SimulatorState.ready, true),
            (.notInFront, false),
            (.needsNewerXcode, false),
            (.ready, true)
        ] {
            try await receive(state, on: phone)
            #expect(store.usesSimulatorFingers == isUsed)
        }
        store.endSimulatorFingers()
        #expect(!store.usesSimulatorFingers)
        #expect(PictureToolPreference.load(from: store.productivityConfig.toolbarDefaults) == nil)
    }

    @Test("Two fingers on the picture go to the Mac as two fingers, also with Pointer [control:client-sim-pinch]")
    func twoFingersGoAsTwoFingers() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await receive(.ready, on: phone)
        for usesPointer in [true, false] {
            let picture = picture(of: store, usesPointer: usesPointer)
            let before = await phone.transport.sentSurfaceInputs.count
            let (first, second) = (touch(80), touch(240))
            picture.touchesBegan([first], with: nil)
            picture.touchesBegan([second], with: nil)
            second.location = CGPoint(x: 280, y: 90)
            picture.touchesMoved([second], with: nil)
            #expect(picture.shouldBlockPinch(touchCount: 2))
            picture.touchesEnded([first], with: nil)
            picture.touchesEnded([second], with: nil)
            await store.sendQueueTail?.value
            let sent = await phone.transport.sentSurfaceInputs.dropFirst(before).map(\.event)
            #expect(sent == [pair(0.25, 0.75), pair(0.25, 0.875), .device(.simulatorFingers(nil))])
        }
    }

    @Test("Each end lifts the fingers on the Mac one time [control:client-sim-release]", arguments: End.allCases)
    private func eachEndLiftsTheFingers(end: End) async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        try await receive(.ready, on: phone)
        let picture = picture(of: store, usesPointer: false)
        let fingers = [touch(80), touch(240)]
        picture.touchesBegan([fingers[0]], with: nil)
        picture.touchesBegan([fingers[1]], with: nil)
        await store.sendQueueTail?.value

        switch end {
        case .otherApp: try await receive(.notInFront, on: phone)
        case .badge: store.endSimulatorFingers()
        case .sheet: await store.setModalPresented(true)
        case .viewOnly: try await receive(.setInputEnabled(false), on: phone)
        case .cancelled: picture.touchesCancelled(Set(fingers), with: nil)
        case .model: store.selectScreenTool(store.screenSetup.model == .touch ? .pointer : .touch)
        case .disconnect: await store.disconnect(reason: "test complete")
        }
        await store.sendQueueTail?.value
        picture.touchesMoved(Set(fingers), with: nil)
        picture.touchesEnded(Set(fingers), with: nil)
        await store.sendQueueTail?.value

        let lifts = await phone.transport.sentSurfaceInputs.filter { $0.event == .device(.simulatorFingers(nil)) }
        #expect(lifts.count == 1)
        #expect(await phone.transport.sentSurfaceInputs.last?.event == .device(.simulatorFingers(nil)))
        await store.disconnect(reason: "test complete")
    }

    @Test("Two fingers end a held key and mouse button on the phone, as they do on the Mac [control:client-sim-keys]")
    func twoFingersEndAHeldKey() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        try await receive(.ready, on: phone)
        store.hold(.modifier(.shift))
        let place = CGPoint(x: 50, y: 50)
        let size = CGSize(width: 100, height: 100)
        await store.handleIndirectPointerBegan(location: place, in: size, buttons: [.right])
        #expect(store.shownKeyModifiers == .shift)
        #expect(store.dispatchedHeldButtons == [.right])
        let picture = picture(of: store, usesPointer: false)
        picture.touchesBegan([touch(80)], with: nil)
        #expect(store.shownKeyModifiers == .shift)
        picture.touchesBegan([touch(240)], with: nil)
        #expect(store.shownKeyModifiers.isEmpty)
        await store.sendQueueTail?.value
        #expect(store.dispatchedHeldButtons.isEmpty)
        let sent = await phone.transport.sentSurfaceInputs.suffix(3).map(\.event)
        #expect(sent == [
            .key(scancode: MacKeycodeMap.shift, isDown: false, modifiers: []),
            .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5),
            pair(0.25, 0.75)
        ])
        await store.disconnect(reason: "test complete")
    }

    @Test("One finger that rests on the picture is a touch after 80 ms [control:client-sim-hold]")
    func restingFingerTouches() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await receive(.ready, on: phone)
        let picture = picture(of: store, usesPointer: true)
        let finger = touch(80)
        picture.touchesBegan([finger], with: nil)
        try await waitForClientCondition(label: "the press") {
            await phone.transport.sentSurfaceInputs.count == 2
        }
        picture.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value
        #expect(await presses(of: phone) == [true, false])
    }

    @Test("An older Mac never gets two fingers and shows no tile [control:client-sim-older]")
    func olderMacGetsNothing() async throws {
        let older = try await phone(isOn: true, features: .v1Baseline.subtracting(.simulatorFingers))
        defer { Task { await older.store.disconnect(reason: "test complete") } }
        #expect(!older.store.usesSimulatorFingers)
        #expect(older.store.simulatorState == nil)
        #expect(!older.store.macModes.map(\.function).contains(.simulatorFingers))
        #expect(older.store.block(of: .simulatorFingers) == .olderMacApp)
    }

    @Test("The tile shows with the Simulator in front, and it keeps the choice [control:client-sim-switch]")
    func switchShowsWithTheSimulator() async throws {
        let phone = try await phone(isOn: false)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        #expect(!store.macModes.map(\.function).contains(.simulatorFingers))
        #expect(store.block(of: .simulatorFingers) == .simulatorNotInFront)
        store.shownFunction = .simulatorFingers
        #expect(store.macModes.map(\.function).contains(.simulatorFingers))
        store.shownFunction = nil
        #expect(store.macModes.map(\.function).contains(.simulatorFingers))
        #expect(store.notedInThisMac.contains(.simulatorFingers))
        store.screenState.searchedFunction = nil
        #expect(!store.macModes.map(\.function).contains(.simulatorFingers))
        try await receive(.needsNewerXcode, on: phone)
        #expect(store.block(of: .simulatorFingers) == .needsNewerXcode)
        try await receive(.ready, on: phone)
        #expect(store.block(of: .simulatorFingers) == nil)
        await store.macModes.first { $0.function == .simulatorFingers }?.run()
        #expect(store.usesSimulatorFingers)
        #expect(PictureToolPreference.load(from: store.productivityConfig.toolbarDefaults) == .simulatorFingers)
        try await receive(.needsNewerXcode, on: phone)
        #expect(store.block(of: .simulatorFingers) == .needsNewerXcode)
        #expect(store.macModes.map(\.function).contains(.simulatorFingers))
    }

    @Test("A drag that brings the Simulator to the front ends as a drag [control:client-sim-drag]")
    func olderDragEndsAsADrag() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let picture = picture(of: store, usesPointer: false)
        let finger = touch(80)
        picture.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        finger.location.x = 160
        picture.touchesMoved([finger], with: SyntheticTouchEvent(at: 1.7))
        try await receive(.ready, on: phone)
        #expect(store.usesSimulatorFingers)
        finger.location.x = 240
        picture.touchesMoved([finger], with: SyntheticTouchEvent(at: 1.8))
        picture.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.9))
        await store.sendQueueTail?.value
        #expect(await presses(of: phone) == [true, false])
        #expect(store.pictureTouchEngine.activeTouches.isEmpty)

        picture.touchesBegan([touch(80)], with: nil)
        picture.touchesBegan([touch(240)], with: nil)
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.last?.event == pair(0.25, 0.75))
    }

    @Test("A lift goes out also while the picture has a fault [control:client-sim-fault]")
    func liftGoesOutDuringAFault() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await receive(.ready, on: phone)
        let picture = picture(of: store, usesPointer: false)
        let fingers = [touch(80), touch(240)]
        picture.touchesBegan([fingers[0]], with: nil)
        picture.touchesBegan([fingers[1]], with: nil)
        await store.sendQueueTail?.value
        store.videoRenderer.handleDisplayLayerFailure()
        #expect(store.readyInputSurfaceRevision == nil)
        picture.touchesEnded(Set(fingers), with: nil)
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.last?.event == .device(.simulatorFingers(nil)))
    }

    @Test("A finger in the mode holds the picture still until it lifts [control:client-sim-held]")
    func fingerHoldsThePicture() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await receive(.ready, on: phone)
        let picture = picture(of: store, usesPointer: true)
        let finger = touch(80)
        #expect(!store.isPictureHeld)
        picture.touchesBegan([finger], with: nil)
        #expect(store.isPictureHeld)
        picture.touchesEnded([finger], with: nil)
        #expect(!store.isPictureHeld)
    }

    @Test("The arrow shows for the trackpad and not for a finger on the picture [control:client-sim-arrow]")
    func arrowShowsForTheTrackpad() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await receive(.ready, on: phone)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .split, isKeyboardShown: false))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceVideoRegionView(
                store: store,
                hostName: "Studio Mac",
                isPrivacyLocked: false,
                showsPointer: true,
                uncoveredBand: nil,
                buttons: .null
            ))
            window.makeKeyAndVisible()
            for (mover, isShown) in [(PointerMover.trackpad, true), (.picture, false), (.mouse, true)] {
                store.cursorState.pointerMover = mover
                try await waitForClientCondition(label: "the arrow for \(mover)") {
                    window.layoutIfNeeded()
                    return hasArrow(window) == isShown
                }
            }
        }
    }

    @Test("VoiceOver says the mode in place of Pointer or Touch [control:client-sim-voiceover]")
    func voiceOverSaysTheMode() async throws {
        let phone = try await phone(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let picture = picture(of: store, usesPointer: true)
        for mode in [VetroFunction.simulatorFingers, nil] {
            picture.mode = mode
            picture.syncAccessibility(isInputEnabled: true, hasRenderedFrame: true, isPrivacyLocked: false)
            #expect((picture.accessibilityValue == String(localized: VetroFunction.simulatorFingers.title)) ==
                (mode != nil))
            #expect((picture.accessibilityHint == String(localized: VetroFunction.simulatorFingers.sentence)) ==
                (mode != nil))
        }
    }

    private func phone(
        isOn: Bool,
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> DisplayFocusClientFixture {
        let defaults = try #require(UserDefaults(suiteName: "vetro.simulator.\(UUID().uuidString)"))
        PictureToolPreference.save(isOn ? .simulatorFingers : nil, to: defaults)
        return try await makeDisplayFocusClientFixture(
            features: features,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
    }

    private func hasArrow(_ view: UIView) -> Bool {
        view is PredictedCursorIndicatorUIView || view.subviews.contains(where: hasArrow)
    }

    private func presses(of phone: DisplayFocusClientFixture) async -> [Bool] {
        await phone.transport.sentSurfaceInputs.compactMap { input in
            if case let .pointerButton(button: .left, isDown: isDown, _, _) = input.event { isDown } else { nil }
        }
    }

    private func receive(_ state: SimulatorState, on phone: DisplayFocusClientFixture) async throws {
        try await receive(.device(.simulatorState(state)), on: phone)
        try await waitForClientCondition(label: "the Simulator \(state)") { phone.store.simulatorState == state }
    }

    private func receive(_ message: ControlMessage, on phone: DisplayFocusClientFixture) async throws {
        try await phone.transport.enqueueInbound(.control(message))
        if case let .setInputEnabled(isEnabled) = message {
            try await waitForClientCondition(label: "the input") { phone.store.isEffectiveInputEnabled == isEnabled }
        }
    }

    private func picture(of store: WorkspaceStore, usesPointer: Bool) -> IndirectPointerCaptureUIView {
        let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: usesPointer)
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        return picture
    }

    private func touch(_ x: CGFloat) -> SyntheticDirectTouch {
        SyntheticDirectTouch(location: CGPoint(x: x, y: 90))
    }

    private func pair(_ first: Float, _ second: Float) -> InputEvent {
        .device(.simulatorFingers(SimulatorFingers(
            first: TouchPoint(x: first, y: 0.5),
            second: TouchPoint(x: second, y: 0.5)
        )))
    }
}

private enum End: CaseIterable {
    case otherApp
    case badge
    case sheet
    case viewOnly
    case cancelled
    case model
    case disconnect
}
