import CoreProtocol
import Testing
import UIKit
@testable import VetroClient

@Suite("One hand holds the left button", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HeldButtonOwnerTests {
    enum Hand: CaseIterable {
        case space
        case picture
        case mouse
        case controller
        case pencil
        case pencilAsFinger

        private static let onThePicture: Set<Self> = [.picture, .pencil, .pencilAsFinger]

        static let pairs = allCases.flatMap { first in
            allCases.filter { $0 != first && !onThePicture.isSuperset(of: [first, $0]) }.map { (first, $0) }
        }.filter { Set([$0, $1]) != [.controller, .pencil] }
    }

    private static let size = CGSize(width: 402, height: 251)

    @Test(
        "The first hand owns the left button, and a second one waits for its own lift [control:client-button-first]",
        arguments: Hand.pairs, [true, false]
    )
    func firstPressOwnsTheButton(pair: (Hand, Hand), secondMovesEarly: Bool) async throws {
        let (first, second) = pair
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: first == .pencil || second == .pencil)
        hands.press(first)
        #expect(await presses(rig) == [true])
        hands.press(second)
        if secondMovesEarly {
            hands.move(second)
        }
        #expect(await presses(rig) == [true])
        hands.lift(first)
        hands.move(second)
        #expect(await presses(rig) == [true, false])
        hands.lift(second)
        #expect(await presses(rig) == [true, false])
        hands.press(second)
        hands.lift(second)
        #expect(await presses(rig) == [true, false, true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("A trigger ends a drag that is ready to lock, and a slide then presses nothing [control:client-button-ready]")
    func triggerEndsTheReadyLock() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: false)
        #expect(rig.store.lockDrag())
        #expect(rig.store.dragLock == .ready)
        hands.press(.controller)
        #expect(rig.store.dragLock == .none)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        rig.move(finger, to: 180, at: 1.1)
        rig.trackpad.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.2))
        hands.lift(.controller)
        #expect(await presses(rig) == [true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("Two fingers that a mouse refused press nothing after its lift [control:client-button-two-fingers]")
    func refusedFingersWaitForTheirLift() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = PointerSurface(width: 400, height: 200)
        let sample = { (id: Int, x: CGFloat) in TrackpadTouchSample(id: id, location: CGPoint(x: x, y: 100)) }
        engine.isButtonTaken = true
        _ = engine.touchesBegan([sample(1, 100)], at: 5, cursor: &cursor)
        #expect(engine.evaluateHoldTimer(at: 5.35, cursor: &cursor).haptic == .dragCueArmed)
        _ = engine.touchesBegan([sample(2, 180)], at: 5.4, cursor: &cursor)
        #expect(engine.touchesMoved([sample(2, 200)], at: 5.45, surface: surface, cursor: &cursor).events.isEmpty)
        engine.isButtonTaken = false
        #expect(engine.touchesMoved([sample(2, 240)], at: 5.5, surface: surface, cursor: &cursor).events.isEmpty)
        #expect(!engine.isDragging)
        _ = engine.touchesEnded([sample(1, 100), sample(2, 240)], at: 5.6, cursor: &cursor)
        #expect(engine.mode == .idle)
    }

    @Test("After the Mac forgot a hold, a mouse that is still down blocks no hand [control:client-button-forgotten]")
    func forgottenMouseBlocksNoHand() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: false)
        hands.press(.mouse)
        #expect(await presses(rig) == [true])
        rig.store.forgetHeldInputs()
        #expect(rig.store.buttonsTaken(from: .trackpad).isEmpty)
        hands.press(.space)
        hands.move(.mouse)
        #expect(await presses(rig) == [true, true])
        hands.lift(.space)
        #expect(await presses(rig) == [true, true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("A finger that stays after a pinch blocks no hand [control:client-button-finished-finger]")
    func finishedFingerBlocksNoHand() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: true)
        rig.store.productivity.devices.simulator = .ready
        rig.store.setSimulatorFingers(isOn: true)
        let fingers = [120, 220].map { SyntheticDirectTouch(location: CGPoint(x: $0, y: 120)) }
        hands.picture.touchesBegan(Set(fingers), with: SyntheticTouchEvent(at: 1))
        #expect(rig.store.buttonsTaken(from: .mouse) == [.left])
        hands.picture.touchesEnded([fingers[0]], with: SyntheticTouchEvent(at: 1.2))
        #expect(rig.store.buttonsTaken(from: .mouse).isEmpty)
        hands.press(.mouse)
        #expect(await presses(rig) == [true])
        hands.picture.touchesEnded([fingers[1]], with: SyntheticTouchEvent(at: 1.4))
        hands.lift(.mouse)
        #expect(await presses(rig) == [true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("A mouse goes up when its own surface goes away [control:client-button-gone]")
    func mouseGoesUpWithItsSurface() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: false)
        hands.press(.mouse)
        rig.store.surfaceWentAway(.picture)
        #expect(await presses(rig) == [true])
        rig.store.surfaceWentAway(.trackpad)
        #expect(await presses(rig) == [true, false])
        hands.move(.mouse)
        #expect(await presses(rig) == [true, false])
        await rig.store.disconnect(reason: "test complete")
    }

    @Test("A new touch keeps no picture number of an older drag [control:client-touch-old-revision]")
    func newTouchForgetsTheOldRevision() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        let hands = Hands(rig: rig, usesPencil: false)
        hands.press(.picture)
        #expect(hands.picture.activeDragSurfaceRevision != nil)
        rig.store.releaseHeldTouches()
        hands.lift(.picture)
        let next = SyntheticDirectTouch(location: CGPoint(x: 200, y: 120))
        hands.picture.touchesBegan([next], with: SyntheticTouchEvent(at: 90))
        #expect(hands.picture.activeDragSurfaceRevision == nil)
        hands.picture.touchesEnded([next], with: SyntheticTouchEvent(at: 90.1))
        await rig.store.disconnect(reason: "test complete")
    }

    private func presses(_ rig: SpaceMouseButtonTests.Rig) async -> [Bool] {
        await rig.sent().compactMap { event in
            switch event {
            case let .pointerButton(.left, isDown, _, _): isDown
            case let .device(.gameMouse(.button(.left, isDown))): isDown
            case .device(.pencil(.down)): true
            case .device(.pencil(.up)): false
            default: nil
            }
        }
    }

    @MainActor
    private final class Hands {
        let store: WorkspaceStore
        let picture: IndirectPointerCaptureUIView
        private let finger = SyntheticDirectTouch(location: CGPoint(x: 120, y: 120))
        private let pencil = SyntheticPencil(at: CGPoint(x: 120, y: 120), force: 1)
        private var time = 1.0

        init(rig: SpaceMouseButtonTests.Rig, usesPencil: Bool) {
            store = rig.store
            picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(origin: .zero, size: HeldButtonOwnerTests.size)
            if usesPencil {
                store.setPencil(isOn: true)
            } else {
                store.setGamepad(isOn: true)
                store.controllerConnected(true)
            }
        }

        func press(_ hand: Hand) {
            time += 10
            switch hand {
            case .space:
                store.setMouseButtonFromKey(isDown: true)
            case .picture:
                finger.location.x = 120
                picture.touchesBegan([finger], with: SyntheticTouchEvent(at: time))
                finger.location.x = 160
                picture.touchesMoved([finger], with: SyntheticTouchEvent(at: time + 0.7))
            case .mouse:
                store.enqueueIndirectPointerBegan(
                    location: CGPoint(x: 50, y: 50), in: HeldButtonOwnerTests.size, buttons: [.left]
                )
            case .controller:
                store.useGamepad { $0.controller = GamepadState(rightTrigger: 255) }
            case .pencil:
                picture.touchesBegan([pencil], with: SyntheticTouchEvent(at: time))
            case .pencilAsFinger:
                pencil.place.x = 120
                picture.touchesBegan([pencil], with: SyntheticTouchEvent(at: time))
                pencil.place.x = 160
                picture.touchesMoved([pencil], with: SyntheticTouchEvent(at: time + 0.1))
            }
        }

        func move(_ hand: Hand) {
            time += 0.8
            switch hand {
            case .space:
                break
            case .picture:
                finger.location.x += 20
                picture.touchesMoved([finger], with: SyntheticTouchEvent(at: time))
            case .mouse:
                store.enqueueIndirectPointerMoved(
                    location: CGPoint(x: 60, y: 50), in: HeldButtonOwnerTests.size, activeButtons: [.left]
                )
            case .controller:
                store.useGamepad {
                    $0.controller = GamepadState(leftStick: GamepadStick(right: 0.5, up: 0), rightTrigger: 255)
                }
            case .pencil, .pencilAsFinger:
                pencil.place.x += 20
                picture.touchesMoved([pencil], with: SyntheticTouchEvent(at: time))
            }
        }

        func lift(_ hand: Hand) {
            switch hand {
            case .space:
                store.setMouseButtonFromKey(isDown: false)
            case .picture:
                picture.touchesEnded([finger], with: SyntheticTouchEvent(at: time + 0.9))
            case .mouse:
                store.enqueueIndirectPointerEnded(
                    location: CGPoint(x: 60, y: 50), in: HeldButtonOwnerTests.size, remainingButtons: []
                )
            case .controller:
                store.useGamepad { $0.controller = .neutral }
            case .pencil, .pencilAsFinger:
                picture.touchesEnded([pencil], with: SyntheticTouchEvent(at: time + 0.9))
            }
        }
    }
}
