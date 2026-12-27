import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("Each surface keeps the rule for the owner of a touch", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct TouchRuleTests {
    @Test(
        "A thumb on the trackpad takes no finger from the Simulator, and all lift [control:client-touch-thumb]",
        arguments: [1, 2], [true, false]
    )
    func thumbTakesNoFinger(count: Int, thumbLiftsFirst: Bool) async throws {
        let rig = try await openRig(tool: .simulatorFingers)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await rig.phone.transport.enqueueInbound(.control(.device(.simulatorState(.ready))))
        try await waitForClientCondition(label: "the Simulator") { store.usesSimulatorFingers }
        let fingers = [finger(80), finger(240)].prefix(count)
        for finger in fingers {
            rig.picture.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        }
        try await waitForClientCondition(label: "the press") { await rig.events().count == (count == 1 ? 2 : 1) }

        let thumb = finger(100)
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1.2))
        thumb.location.x = 160
        rig.trackpad.touchesMoved([thumb], with: SyntheticTouchEvent(at: 1.3))
        for finger in fingers {
            finger.location.x += 16
            rig.picture.touchesMoved([finger], with: SyntheticTouchEvent(at: 1.4))
        }
        if thumbLiftsFirst {
            rig.trackpad.touchesEnded([thumb], with: SyntheticTouchEvent(at: 1.5))
        }
        rig.picture.touchesEnded(Set(fingers), with: SyntheticTouchEvent(at: 1.6))
        #expect(store.productivity.deviceTouches.simulatorFingers.mode == .idle)
        rig.trackpad.touchesEnded(thumbLiftsFirst ? [] : [thumb], with: SyntheticTouchEvent(at: 1.7))

        let events = await rig.events()
        if count == 1 {
            #expect(events.compactMap(press) == [true, false])
            #expect(events.filter(isMove).allSatisfy { $0 != .pointerMove(normalizedX: 0.5, normalizedY: 0.5) })
        } else {
            #expect(events == [pair(0.25, 0.75), pair(0.3, 0.75), pair(0.3, 0.8), .device(.simulatorFingers(nil))])
        }
    }

    @Test("While the Pencil is on the trackpad, a palm types no key and presses no button [control:client-touch-palm]")
    func palmTypesNothing() async throws {
        let rig = try await openRig(tool: .pencil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let keys = KeyboardTouchController(store: store, feedback: SystemKeyFeedbackPlayer.shared)
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        rig.trackpad.touchesBegan([pencil], with: SyntheticTouchEvent(at: 1))
        pencil.place.x = 120
        rig.trackpad.touchesMoved([pencil], with: SyntheticTouchEvent(at: 1.6))
        #expect(store.isSpaceTheMouseButton)
        tap("space", on: keys)
        tap("a", on: keys)
        rig.trackpad.touchesEnded([pencil], with: SyntheticTouchEvent(at: 2))
        tap("a", on: keys)
        #expect(await rig.events().allSatisfy(isMove))

        store.productivity.deviceTouches.pencil.lastUse = -1
        for surface in [TouchSurface.trackpad, .keys, .picture] {
            store.pencilHovers(isNear: true, on: surface)
            #expect(store.isPencilInUse)
            tap("a", on: keys)
            #expect(store.productivity.deviceTouches.owners.isEmpty)
            store.pencilHovers(isNear: false, on: surface)
            store.productivity.deviceTouches.pencil.lastUse = -1
        }
        #expect(await rig.events().allSatisfy(isMove))
        tap("a", on: keys)
        #expect(await rig.events().filter { !isMove($0) }.count == 2)
    }

    @Test("In one event, only the Pencil starts, and a gone keyboard ends its hover [control:client-touch-event]")
    func pencilStartsBeforeThePalm() async throws {
        let rig = try await openRig(tool: .pencil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        for _ in 0 ..< 8 {
            let watch = ControlTouchWatch(store: store)
            let (palm, pencil) = (finger(40), SyntheticPencil(at: CGPoint(x: 60, y: 10), force: 1))
            watch.touchesBegan([palm, pencil], with: SyntheticTouchEvent(at: 1))
            #expect(store.owner(of: palm) == nil)
            #expect(store.owner(of: pencil) == .keys)
            watch.reset()
            try await waitForClientCondition(label: "the lifts") {
                store.productivity.deviceTouches.owners.isEmpty
            }
            store.productivity.deviceTouches.pencil.lastUse = -1
        }
        let keyboard = KeyboardTouchUIView(
            controller: KeyboardTouchController(store: store, feedback: SystemKeyFeedbackPlayer.shared),
            placement: KeyboardPlacement(arrangement: .block, panels: [rig.picture.frame], bottomInset: 0)
        )
        try await TestWindowLease.withWindow(frame: rig.picture.frame) { window in
            window.addSubview(keyboard)
            store.pencilHovers(isNear: true, on: .keys)
            keyboard.removeFromSuperview()
            #expect(store.screenState.pencilSurface == nil)
        }
    }

    @Test(
        "Draw With Pencil, Simulator Fingers and Gamepad: a start of one ends the others [control:client-touch-tools]"
    )
    func oneToolIsOn() async throws {
        let rig = try await openRig(tool: .pencil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        rig.picture.touchesBegan([SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)], with: nil)
        store.setSimulatorFingers(isOn: true)
        #expect(await rig.events().suffix(2) == [.device(.pencil(.cancel)), .device(.pencil(.leave))])
        #expect(store.wantsSimulatorFingers)
        #expect(!store.wantsPencil)
        store.setPencil(isOn: false)
        #expect(store.wantsSimulatorFingers)

        store.setGamepad(isOn: true)
        #expect(store.pictureTool == nil)
        #expect(PictureToolPreference.load(from: store.productivityConfig.toolbarDefaults) == nil)
        store.pencilTapped()
        #expect(store.screenSetup.hasGamepad)
        store.setGamepadTouchesPicture(true)
        let before = await rig.events().count
        let tap = finger(80)
        rig.picture.touchesBegan([tap], with: SyntheticTouchEvent(at: 3))
        rig.picture.touchesEnded([tap], with: SyntheticTouchEvent(at: 3.05))
        #expect(await rig.events().dropFirst(before).compactMap(press) == [true, false])

        store.setPencil(isOn: true)
        #expect(store.drawsWithPencil)
        #expect(!store.screenSetup.hasGamepad)
    }

    @Test("A touch that is down when a tool starts leaves no old record [control:client-touch-records]")
    func oldTouchLeavesNoRecord() async throws {
        let rig = try await openRig(tool: nil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        rig.picture.touchesBegan([pencil], with: SyntheticTouchEvent(at: 1))
        store.pencilTapped()
        rig.picture.touchesEnded([pencil], with: SyntheticTouchEvent(at: 1.5))
        #expect(rig.picture.directTouchIdentifiers.isEmpty)
        #expect(rig.picture.suppressedDirectTouches.isEmpty)

        store.setSimulatorFingers(isOn: true)
        store.screenState.pictureReturnDelay = .zero
        store.screenState.typingView = .typing
        let fingers = [finger(80), finger(240)]
        rig.picture.touchesBegan(Set(fingers), with: SyntheticTouchEvent(at: 2))
        rig.picture.handlePinch(state: .began, scale: 1, location: CGPoint(x: 160, y: 90), touchCount: 2)
        #expect(rig.picture.suppressedDirectTouches.count == 2)
        try await rig.phone.transport.enqueueInbound(.control(.device(.simulatorState(.ready))))
        try await waitForClientCondition(label: "the Simulator") { store.usesSimulatorFingers }
        rig.picture.touchesEnded(Set(fingers), with: SyntheticTouchEvent(at: 2.5))
        #expect(rig.picture.suppressedDirectTouches.isEmpty)
        try await waitForClientCondition(label: "the picture comes back") { store.screenState.typingView == .idle }

        store.setSimulatorFingers(isOn: false)
        rig.picture.handlePinch(state: .ended, scale: 1, location: CGPoint(x: 160, y: 90), touchCount: 0)
        rig.picture.touchesBegan(Set(fingers), with: SyntheticTouchEvent(at: 3))
        rig.picture.handlePinch(state: .began, scale: 1, location: CGPoint(x: 160, y: 90), touchCount: 2)
        #expect(rig.picture.suppressedDirectTouches.count == 2)
        store.pencilTapped()
        rig.picture.touchesEnded(Set(fingers), with: SyntheticTouchEvent(at: 3.5))
        #expect(rig.picture.suppressedDirectTouches.isEmpty)
    }

    @Test("A surface that goes away in the middle of a drag lifts the button one time [control:client-touch-gone]")
    func goneSurfaceLiftsTheButton() async throws {
        let rig = try await openRig(tool: nil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let drag = finger(80)
        try await TestWindowLease.withWindow(frame: rig.picture.frame) { window in
            window.addSubview(rig.picture)
            rig.picture.touchesBegan([drag], with: SyntheticTouchEvent(at: 1))
            drag.location.x = 160
            rig.picture.touchesMoved([drag], with: SyntheticTouchEvent(at: 1.7))
            #expect(await rig.events().compactMap(press) == [true])
            rig.picture.removeFromSuperview()
            #expect(await rig.events().compactMap(press) == [true, false])
        }
        drag.location.x = 240
        rig.picture.touchesMoved([drag], with: SyntheticTouchEvent(at: 1.8))
        rig.picture.touchesEnded([drag], with: SyntheticTouchEvent(at: 1.9))
        #expect(await rig.events().compactMap(press) == [true, false])
        #expect(rig.picture.directTouchIdentifiers.isEmpty)
        #expect(!store.isPictureTouched)
    }

    @Test("A palm on the Shortcut Bar runs nothing, and the Pencil and VoiceOver run it [control:client-touch-bar]")
    func palmRunsNoShortcut() async throws {
        let rig = try await openRig(tool: .pencil)
        let store = rig.phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let bar = ShortcutBarView(store: store, height: 36)
        let watch = ControlTouchWatch(store: store)
        var runs = 0
        store.pencilHovers(isNear: true, on: .picture)
        let palm = finger(40)
        watch.touchesBegan([palm], with: SyntheticTouchEvent(at: 1))
        store.pencilHovers(isNear: false, on: .picture)
        store.productivity.deviceTouches.pencil.lastUse = -1
        bar.use { runs += 1 }
        #expect(store.isPalmOnControls)

        let pencil = SyntheticPencil(at: CGPoint(x: 60, y: 10), force: 1)
        watch.touchesBegan([pencil], with: SyntheticTouchEvent(at: 2))
        bar.use { runs += 1 }
        try await waitForClientCondition(label: "the shortcut of the Pencil") { runs == 1 }
        watch.reset()
        try await waitForClientCondition(label: "each touch is over") { !store.isPalmOnControls }
        bar.use { runs += 1 }
        try await waitForClientCondition(label: "the shortcut of VoiceOver") { runs == 2 }
    }

    private struct Rig {
        let phone: DisplayFocusClientFixture
        let picture: IndirectPointerCaptureUIView
        let trackpad: TrackpadControlUIView

        @MainActor
        func events() async -> [InputEvent] {
            await phone.store.sendQueueTail?.value
            return await phone.transport.sentSurfaceInputs.map(\.event)
        }
    }

    private func openRig(tool: PictureTool?) async throws -> Rig {
        let defaults = try #require(UserDefaults(suiteName: "vetro.touch.\(UUID().uuidString)"))
        PictureToolPreference.save(tool, to: defaults)
        let phone = try await makeDisplayFocusClientFixture(
            features: .v1Baseline,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        let frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let picture = IndirectPointerCaptureUIView(store: phone.store, isRelativeTrackpadModeActive: false)
        picture.frame = frame
        let trackpad = TrackpadControlUIView(store: phone.store)
        trackpad.frame = frame
        return Rig(phone: phone, picture: picture, trackpad: trackpad)
    }

    private func tap(_ key: String, on keys: KeyboardTouchController) {
        let placement = KeyboardPlacement(
            arrangement: .block,
            panels: [CGRect(x: 0, y: 0, width: 402, height: 360)],
            bottomInset: 34
        )
        let frame = keys.plan(for: placement).keys.first { $0.id == key }?.frame ?? .zero
        let id = keys.store.makeTouchID()
        let place = CGPoint(x: frame.midX, y: frame.midY)
        if keys.began(id: id, at: place, on: placement, at: 1) != nil {
            keys.ended(id: id, isOnKey: true, at: 1.05)
        }
    }

    private func finger(_ x: CGFloat) -> SyntheticDirectTouch {
        SyntheticDirectTouch(location: CGPoint(x: x, y: 90))
    }

    private func press(_ event: InputEvent) -> Bool? {
        if case let .pointerButton(button: .left, isDown: isDown, _, _) = event { isDown } else { nil }
    }

    private func isMove(_ event: InputEvent) -> Bool {
        if case .pointerMove = event { true } else { false }
    }

    private func pair(_ first: Float, _ second: Float) -> InputEvent {
        .device(.simulatorFingers(SimulatorFingers(
            first: TouchPoint(x: first, y: 0.5),
            second: TouchPoint(x: second, y: 0.5)
        )))
    }
}
