import CoreProtocol
import Testing
import UIKit
@testable import VetroClient

extension DragLockSessionTests {
    @Test(
        "A tap of the Pencil or of a Simulator finger only drops the item [control:drag-lock-tool-tap]",
        arguments: [(PictureTool.pencil, [1]), (.pencil, [2]), (.simulatorFingers, [1])]
    )
    func toolTapOnlyDrops(tool: PictureTool, landings: [Int]) async throws {
        try await withLockedDrag { rig in
            let sentBefore = await rig.sent().count
            touch(with: tool, landings: landings, drift: 4, on: rig)
            #expect(rig.store.dragLock == .none)
            #expect(await buttons(rig) == [true, false])
            #expect(await rig.sent().count == sentBefore + 1)
            #expect(rig.store.menus.notice == nil)
        }
    }

    @Test(
        "A stroke, a pinch and two fingers keep the item and say why [control:drag-lock-tool-stroke]",
        arguments: [
            (PictureTool.pencil, [1], CGFloat(40)), (.simulatorFingers, [1], 40),
            (.simulatorFingers, [2], 0), (.simulatorFingers, [1, 1], 0)
        ]
    )
    func toolStrokeKeepsTheItem(tool: PictureTool, landings: [Int], drift: CGFloat) async throws {
        try await withLockedDrag { rig in
            let sentBefore = await rig.sent().count
            touch(with: tool, landings: landings, drift: drift, on: rig)
            #expect(rig.store.dragLock == .locked)
            #expect(await rig.sent().count == sentBefore)
            #expect(rig.store.menus.notice?.key == Self.dropFirst)

            touch(with: tool, landings: [1], drift: 0, on: rig)
            #expect(await buttons(rig) == [true, false])
        }
    }

    @Test("Lock Drag of VoiceOver beside a Simulator finger leaves no button down [control:drag-lock-beside-finger]")
    func lockBesideAFingerLeavesNoButton() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        rig.store.productivity.devices.pictureTool = .simulatorFingers
        rig.store.productivity.devices.simulator = .ready
        let picture = makePicture(rig)
        let first = SyntheticDirectTouch(location: CGPoint(x: 80, y: 120))
        picture.touchesBegan([first], with: SyntheticTouchEvent(at: 1))
        first.location.x = 120
        picture.touchesMoved([first], with: SyntheticTouchEvent(at: 1.1))
        #expect(await buttons(rig) == [true])
        #expect(!rig.store.lockDrag())
        let second = SyntheticDirectTouch(location: CGPoint(x: 300, y: 120))
        picture.touchesBegan([second], with: SyntheticTouchEvent(at: 1.2))
        picture.touchesEnded([first, second], with: SyntheticTouchEvent(at: 1.3))
        #expect(await buttons(rig) == [true, false])

        picture.touchesBegan([second], with: SyntheticTouchEvent(at: 2))
        picture.touchesEnded([second], with: SyntheticTouchEvent(at: 2.05))
        #expect(await buttons(rig) == [true, false, true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("A trigger of a controller waits for the drop and for its own lift [control:drag-lock-controller]")
    func triggerWaitsForTheDrop() async throws {
        try await withLockedDrag(prepare: { store in
            store.setGamepad(isOn: true)
            store.controllerConnected(true)
        }, { rig in
            let pulled = GamepadState(rightTrigger: 255)
            let sentBefore = await rig.sent().count
            rig.store.useGamepad { $0.controller = pulled }
            #expect(rig.store.dragLock == .locked)
            #expect(rig.store.menus.notice?.key == Self.dropFirst)
            #expect(await rig.sent().count == sentBefore)

            rig.store.dropLockedItem()
            rig.store.useGamepad { $0.controller = pulled }
            #expect(await rig.sent().count == sentBefore + 1)
            for state in [GamepadState.neutral, pulled] {
                rig.store.useGamepad { $0.controller = state }
            }
            #expect(await rig.sent().last == .device(.gameMouse(.button(.left, isDown: true))))
            #expect(await buttons(rig) == [true, false])
        })
    }

    enum Change: CaseIterable {
        case pencilTap
        case pencilBadge
        case simulatorBadge
        case controllerMessage
    }

    @Test("No start and no end of a tool drops the item [control:drag-lock-tool-change]", arguments: Change.allCases)
    func toolWaitsForTheDrop(change: Change) async throws {
        try await withLockedDrag { rig in
            let store = rig.store
            let tool: PictureTool? = switch change {
            case .pencilTap, .controllerMessage: nil
            case .pencilBadge: .pencil
            case .simulatorBadge: .simulatorFingers
            }
            store.productivity.devices.pictureTool = tool
            store.productivity.devices.simulator = .ready
            switch change {
            case .pencilTap: store.pencilTapped()
            case .pencilBadge: store.endPencil()
            case .simulatorBadge: store.endSimulatorFingers()
            case .controllerMessage: store.useController()
            }
            #expect(store.pictureTool == tool)
            #expect(!store.screenSetup.hasGamepad)
            #expect(store.dragLock == .locked)
            #expect(store.menus.notice?.key == Self.dropFirst)
            #expect(await buttons(rig) == [true])
        }
    }

    @Test("A controller that goes away drops nothing, and its button waits too [control:drag-lock-controller-gone]")
    func goneControllerKeepsTheItem() async throws {
        try await withLockedDrag(prepare: { store in
            store.setGamepad(isOn: true)
            store.controllerConnected(true)
        }, { rig in
            rig.store.controllerConnected(false)
            #expect(rig.store.menus.notice == nil)
            rig.store.selectScreenTool(.keyboard)
            #expect(rig.store.screenSetup.hasGamepad)
            #expect(rig.store.menus.notice?.key == Self.dropFirst)
            rig.store.switchGamepadTouches()
            #expect(rig.store.menus.notice?.key == Self.dropFirst)
            #expect(rig.store.gamepad.touchesPicture)
            #expect(rig.store.dragLock == .locked)

            rig.store.dropLockedItem()
            rig.store.switchGamepadTouches()
            #expect(rig.store.showsGamepadControls)
            #expect(await buttons(rig) == [true, false])
        })
    }

    @Test("Leave Gamepad asks for the drop first, and then it ends the form [control:client-gamepad-leave]")
    func leaveGamepadWaitsForTheDrop() async throws {
        try await withLockedDrag(prepare: { $0.setGamepad(isOn: true) }, { rig in
            rig.store.useGamepadTool(.leave)
            #expect(rig.store.screenSetup.hasGamepad)
            #expect(rig.store.menus.notice?.key == Self.dropFirst)
            #expect(rig.store.dragLock == .locked)

            rig.store.dropLockedItem()
            rig.store.useGamepadTool(.leave)
            #expect(!rig.store.screenSetup.hasGamepad)
            #expect(await buttons(rig) == [true, false])
        })
    }

    @Test("The end of the move of the controls keeps the item [control:drag-lock-places]")
    func endOfTheMoveKeepsTheItem() async throws {
        try await withLockedDrag(prepare: { store in
            store.setGamepad(isOn: true)
            store.setGamepadMoving(true)
        }, { rig in
            rig.store.stopMovingGamepad()
            #expect(!rig.store.gamepad.isMoving)
            #expect(rig.store.dragLock == .locked)
            #expect(await buttons(rig) == [true])
        })
    }

    @Test("While a trigger holds the left button, no drag locks [control:drag-lock-old-trigger]")
    func heldTriggerAllowsNoLock() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        rig.store.setGamepad(isOn: true)
        rig.store.controllerConnected(true)
        rig.store.useGamepad { $0.controller = GamepadState(rightTrigger: 255) }
        #expect(!rig.store.lockDrag())
        #expect(rig.store.dragLock == .none)
        rig.store.useGamepad { $0.controller = .neutral }
        #expect(rig.store.lockDrag())
        #expect(await buttons(rig).isEmpty)
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("The Pencil near the picture and a pinch keep the item at its place [control:drag-lock-pencil-near]")
    func nearPencilAndPinchKeepTheItem() async throws {
        try await withLockedDrag { rig in
            let sentBefore = await rig.sent().count
            let place = rig.store.cursorState.normalizedPosition
            rig.store.productivity.devices.pictureTool = .pencil
            let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: true)
            picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
            #expect(!picture.gestureRecognizerShouldBegin(picture.pinchGestureRecognizer))
            #expect(rig.store.menus.notice?.key == Self.dropFirst)
            picture.handlePinch(state: .began, scale: 1, location: CGPoint(x: 200, y: 120), touchCount: 2)
            #expect(rig.store.dragLock == .locked)

            picture.pencilHovers(.changed, at: CGPoint(x: 20, y: 20), altitude: 1, azimuth: 0)
            #expect(rig.store.isPencilInUse)
            #expect(rig.store.cursorState.normalizedPosition == place)
            #expect(await rig.sent().count == sentBefore)
        }
    }

    @Test("A mouse that connects during the drag changes the view after the drop [control:drag-lock-hardware]")
    func mouseWaitsForTheDrop() async throws {
        try await withLockedDrag { rig in
            rig.store.hardwareInputChanged(isConnected: true)
            #expect(rig.store.screenSetup.view == .split)
            #expect(rig.store.dragLock == .locked)
            rig.store.dropLockedItem()
            try await waitForClientCondition(label: "the view for the mouse") { rig.store.screenSetup.view == .full }
            #expect(rig.store.screenState.hasHardwareInput)
            #expect(await buttons(rig) == [true, false])
        }
    }

    private static let dropFirst = "Tap to drop the item first, then try again."

    private func touch(with tool: PictureTool, landings: [Int], drift: CGFloat, on rig: SpaceMouseButtonTests.Rig) {
        rig.store.productivity.devices.pictureTool = tool
        rig.store.productivity.devices.simulator = .ready
        #expect(tool == .pencil ? rig.store.drawsWithPencil : rig.store.usesSimulatorFingers)
        let picture = makePicture(rig)
        let (pencil, finger) = (
            SyntheticPencil(at: CGPoint(x: 80, y: 120), force: 1),
            SyntheticDirectTouch(location: CGPoint(x: 80, y: 120))
        )
        var waiting = [tool == .pencil ? pencil : finger, SyntheticDirectTouch(location: CGPoint(x: 300, y: 120))]
        var down: Set<UITouch> = []
        for count in landings {
            let landing = Set(waiting.prefix(count))
            waiting.removeFirst(count)
            picture.touchesBegan(landing, with: SyntheticTouchEvent(at: 9))
            down.formUnion(landing)
        }
        pencil.place.x += drift
        finger.location.x += drift
        picture.touchesMoved(down, with: SyntheticTouchEvent(at: 9.05))
        picture.touchesEnded(down, with: SyntheticTouchEvent(at: 9.1))
        #expect(!rig.store.screenState.hasDeviceTouch)
    }

    private func makePicture(_ rig: SpaceMouseButtonTests.Rig) -> IndirectPointerCaptureUIView {
        let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
        return picture
    }
}
