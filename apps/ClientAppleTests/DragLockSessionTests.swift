import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("Drag Lock in a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct DragLockSessionTests {
    enum End: CaseIterable {
        case model
        case view
        case sheet
        case lostInput
        case cancelledTouch
    }

    @MainActor
    struct Hold {
        let view: UIView
        let isWaiting: () -> Bool
        let finishWait: () -> Void
    }

    enum HoldSurface: CaseIterable {
        case trackpad
        case picture

        @MainActor
        func hold(on rig: SpaceMouseButtonTests.Rig) -> Hold {
            switch self {
            case .trackpad:
                let trackpad = rig.trackpad
                return Hold(view: trackpad, isWaiting: { trackpad.holdTimer != nil }, finishWait: {
                    trackpad.holdTimerFired()
                })
            case .picture:
                let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: true)
                picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
                return Hold(view: picture, isWaiting: { picture.relativeHoldTimer != nil }, finishWait: {
                    picture.evaluateRelativeHoldTimer(at: CACurrentMediaTime())
                })
            }
        }
    }

    @Test("Each end of a locked drag gives one release [control:drag-lock-session-end]", arguments: End.allCases)
    func eachEndReleasesOneTime(end: End) async throws {
        try await withLockedDrag { rig in
            let store = rig.store
            switch end {
            case .model:
                store.selectScreenTool(.touch)
            case .view:
                store.selectScreenTool(.split)
            case .sheet:
                store.updateWorkspaceFocus(false, reason: .workspaceBlurred)
            case .lostInput:
                await store.releaseHeldInputsWithoutPause()
            case .cancelledTouch:
                let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
                rig.trackpad.touchesBegan([finger], with: SyntheticTouchEvent(at: 9))
                rig.trackpad.touchesCancelled([finger], with: SyntheticTouchEvent(at: 9.1))
            }
            #expect(await buttons(rig) == [true, false])
            #expect(store.dragLock == .none)
        }
    }

    @Test("The keyboard and typed letters keep the locked drag [control:drag-lock-keyboard-stays]")
    func keyboardKeepsTheDrag() async throws {
        try await withLockedDrag { rig in
            rig.store.selectScreenTool(.keyboard)
            rig.store.selectScreenTool(.keyboard)
            rig.tap(rig.key("a"))
            #expect(await buttons(rig) == [true])
            #expect(rig.store.dragLock == .locked)
        }
    }

    @Test("In Touch, a finger on the picture drops the item and does nothing else [control:drag-lock-picture-touch]")
    func pictureTouchOnlyDrops() async throws {
        try await withLockedDrag(model: .touch) { rig in
            let count = await rig.sent().count
            let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
            let finger = SyntheticDirectTouch(location: CGPoint(x: 300, y: 40))
            picture.touchesBegan([finger], with: SyntheticTouchEvent(at: 9))
            picture.touchesEnded([finger], with: SyntheticTouchEvent(at: 9.1))
            #expect(await buttons(rig) == [true, false])
            #expect(await rig.sent().count == count + 1)
        }
    }

    @Test("A mouse click drops the item first and then clicks [control:drag-lock-mouse]")
    func mouseDropsFirst() async throws {
        try await withLockedDrag { rig in
            let size = CGSize(width: 400, height: 200)
            rig.store.enqueueIndirectPointerBegan(location: .zero, in: size, buttons: [.left])
            rig.store.enqueueIndirectPointerEnded(location: .zero, in: size, remainingButtons: [])
            #expect(await buttons(rig) == [true, false, true, false])
        }
    }

    @Test("A drop with no picture still releases the button [control:drag-lock-no-picture]")
    func dropWithNoPictureReleases() async throws {
        try await withLockedDrag { rig in
            rig.store.videoRenderer.handleDisplayLayerFailure()
            #expect(rig.store.readyInputSurfaceRevision == nil)
            rig.store.dropLockedItem()
            #expect(await buttons(rig) == [true, false])
        }
    }

    @Test(
        "A Mac that refuses input starts no hold [control:drag-lock-refused]",
        arguments: [InputBlockReason.passwordField, .screenLocked], HoldSurface.allCases
    )
    func refusedInputStartsNoHold(reason: InputBlockReason, surface: HoldSurface) async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let hold = surface.hold(on: rig)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        hold.view.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        #expect(hold.isWaiting())
        rig.store.handleIncomingInputBlock(reason)
        hold.finishWait()
        #expect(!rig.store.cursorState.isHoldCueActive)
        hold.view.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.1))
        hold.view.touchesBegan([finger], with: SyntheticTouchEvent(at: 2))
        #expect(!hold.isWaiting())
        #expect(!rig.store.lockDrag())
        #expect(rig.store.dragLock == .none)
        #expect(rig.store.visibleInputBlock == reason)
    }

    @Test(
        "A front app that Vetro cannot control stops no drag [control:drag-lock-front-app]",
        arguments: HoldSurface.allCases
    )
    func blockedFrontAppStopsNoDrag(surface: HoldSurface) async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.store.handleIncomingInputBlock(.accessibilityMissing)
        let hold = surface.hold(on: rig)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        hold.view.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        #expect(hold.isWaiting())
        hold.finishWait()
        hold.finishWait()
        #expect(rig.store.dragLock == .ready)
        finger.location.x = 160
        hold.view.touchesMoved([finger], with: SyntheticTouchEvent(at: 3))
        hold.view.touchesEnded([finger], with: SyntheticTouchEvent(at: 3.1))
        rig.store.handleIncomingInputBlock(nil)
        rig.store.handleIncomingInputBlock(.accessibilityMissing)
        #expect(rig.store.dragLock == .locked)
        #expect(await buttons(rig) == [true])

        rig.store.dropLockedItem()
        #expect(rig.store.lockDrag())
    }

    @Test("A new Mac window ends the lock with no second release and no ping [control:drag-lock-new-surface]")
    func newSurfaceEndsTheLock() async throws {
        try await withLockedDrag { rig in
            let store = rig.store
            let outcome = try #require(store.displayFocusState.activeOutcome)
            try store.applySurfaceChanged(SurfaceOutcome(
                requestID: nil,
                surfaceRevision: outcome.surfaceRevision + 1,
                surface: outcome.surface
            ))
            await store.productivity.deviceTouches.holdSign.task?.value
            #expect(store.dragLock == .none)
            #expect(await buttons(rig) == [true])
        }
    }

    @Test("The next Session starts with no lock [control:drag-lock-new-session]")
    func sessionEndClearsTheLock() async throws {
        try await withLockedDrag { rig in
            await rig.store.disconnect(reason: "test complete")
            #expect(rig.store.dragLock == .none)
            #expect(!rig.store.cursorState.isDragging)
        }
    }

    @Test("VoiceOver locks and drops with one action, and it says the next step [control:drag-lock-assistive]")
    func actionLocksAndDrops() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        for (name, value) in [("Lock Drag", "Slide to drag"), ("Drop", nil)] as [(String, String?)] {
            rig.trackpad.syncAccessibility(isInputEnabled: true)
            let action = try #require(rig.trackpad.accessibilityCustomActions?.first)
            #expect(action.name == name)
            #expect(action.actionHandler?(action) == true)
            rig.trackpad.syncAccessibility(isInputEnabled: true)
            #expect(rig.trackpad.accessibilityValue == value)
        }
        #expect(await rig.sent().isEmpty)

        let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: true)
        for (mode, names) in [
            (nil, ["Lock Drag", "Hide Keyboard"]), (.pencil, ["Hide Keyboard"])
        ] as [(VetroFunction?, [String])] {
            picture.mode = mode
            picture.syncAccessibility(isInputEnabled: true, hasRenderedFrame: true)
            #expect(picture.accessibilityCustomActions?.map(\.name) == names)
        }
    }

    @Test("The phone gives a sign of life while a button is down, and none after it [control:held-button-ping]")
    func heldButtonSendsPings() async throws {
        try await withLockedDrag(signInterval: .milliseconds(40)) { rig in
            try await waitForClientCondition(label: "the first sign of life") {
                await rig.transport.pingCount >= 1
            }
            rig.store.dropLockedItem()
            await rig.store.productivity.deviceTouches.holdSign.task?.value
            await rig.store.sendQueueTail?.value
            let pings = await rig.transport.pingCount
            try await Task.sleep(for: rig.store.productivity.deviceTouches.holdSign.interval * 2)
            #expect(await rig.transport.pingCount == pings)
            #expect(await buttons(rig) == [true, false])
        }
    }

    @Test("A Mac that gives no answer ends the lock on the phone too [control:drag-lock-silent-mac]")
    func silentMacEndsTheLock() async throws {
        try await withLockedDrag(signInterval: .milliseconds(20)) { rig in
            await rig.transport.stopAnsweringPings()
            await rig.store.productivity.deviceTouches.holdSign.task?.value
            #expect(rig.store.dragLock == .none)
            #expect(await buttons(rig) == [true, false])
        }
    }

    @Test("A mouse button that the phone released waits for a new press [control:mouse-button-silent-mac]")
    func releasedMouseButtonWaitsForANewPress() async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let size = CGSize(width: 400, height: 200)
        await rig.transport.stopAnsweringPings()
        rig.store.productivity.deviceTouches.holdSign.interval = .milliseconds(20)
        rig.store.enqueueIndirectPointerBegan(location: .zero, in: size, buttons: [.left])
        #expect(await buttons(rig) == [true])
        await rig.store.productivity.deviceTouches.holdSign.task?.value
        #expect(await buttons(rig) == [true, false])

        let move = { (held: Set<MouseButton>) in
            _ = rig.store.enqueueIndirectPointerMoved(location: .zero, in: size, activeButtons: held)
        }
        move([.left])
        #expect(await buttons(rig) == [true, false])
        rig.store.productivity.deviceTouches.holdSign.interval = .seconds(60)
        move([.left, .right])
        #expect(await buttons(rig) == [true, false, true])
        move([.right])
        move([.left, .right])
        #expect(await buttons(rig) == [true, false, true, true])
        rig.store.enqueueIndirectPointerEnded(location: .zero, in: size, remainingButtons: [])
        rig.store.enqueueIndirectPointerBegan(location: .zero, in: size, buttons: [.left])
        #expect(await buttons(rig) == [true, false, true, true, false, false, true])
    }

    @Test("When the Mac let go, the lock and its sign at the pointer go away [control:drag-lock-let-go]")
    func macThatLetGoEndsTheLock() async throws {
        try await withLockedDrag { rig in
            #expect(rig.store.cursorState.isDragging)
            try await rig.transport.enqueueInbound(.control(.device(.letGo)))
            await rig.store.productivity.deviceTouches.holdSign.task?.value
            #expect(rig.store.dragLock == .none)
            #expect(!rig.store.cursorState.isDragging)
            #expect(await buttons(rig) == [true, false])
        }
    }

    @Test("A password field on the Mac ends the lock [control:drag-lock-block]")
    func blockEndsTheLock() async throws {
        try await withLockedDrag { rig in
            rig.store.handleIncomingInputBlock(.passwordField)
            #expect(rig.store.dragLock == .none)
            #expect(await buttons(rig) == [true, false])
        }
    }

    func buttons(_ rig: SpaceMouseButtonTests.Rig) async -> [Bool] {
        await rig.sent().compactMap { if case let .pointerButton(_, isDown, _, _) = $0 { isDown } else { nil } }
    }

    func withLockedDrag(
        model: ScreenModel = .pointer,
        signInterval: Duration = .milliseconds(100),
        prepare: @MainActor (WorkspaceStore) -> Void = { _ in },
        _ body: @MainActor (SpaceMouseButtonTests.Rig) async throws -> Void
    ) async throws {
        let rig = try await SpaceMouseButtonTests().makeRig()
        rig.store.applyScreenSetup(ScreenSetup(model: model, view: .split, isKeyboardShown: true))
        rig.store.productivity.deviceTouches.holdSign.interval = signInterval
        prepare(rig.store)
        rig.store.lockItem()
        #expect(await buttons(rig) == [true])
        try await body(rig)
        await rig.store.disconnect(reason: "test complete")
    }
}

extension WorkspaceStore {
    func lockItem() {
        let trackpad = TrackpadControlUIView(store: self)
        trackpad.frame = CGRect(x: 0, y: 0, width: 402, height: 201)
        #expect(lockDrag())
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        trackpad.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        finger.location.x = 160
        trackpad.touchesMoved([finger], with: SyntheticTouchEvent(at: 1.1))
        trackpad.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.2))
        #expect(dragLock == .locked)
    }
}
