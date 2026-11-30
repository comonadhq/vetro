import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Client Trackpad Gestures, Physical Mouse, and Physical Keyboard")
struct ClientInputTests {
    private struct SwipeCase {
        let dx: CGFloat
        let dy: CGFloat
        let expected: SystemAction
    }

    @Test("Trackpad emits tap, right-click, and 2-finger scroll [control:client-trackpad-gestures]")
    func trackpadTapRightClickAndScroll() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)
        let f1 = TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100))
        let f1End = TrackpadTouchSample(id: 1, location: CGPoint(x: 102, y: 101))

        #expect(engine.touchesBegan([f1], at: 1.0, surfaceSize: surface, cursor: &cursor).events.isEmpty)
        let tapUp = engine.touchesEnded([f1End], at: 1.12, surfaceSize: surface, cursor: &cursor)
        #expect(
            tapUp.events == [
                .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
            ]
        )

        let pairA = [
            TrackpadTouchSample(id: 2, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 150, y: 100))
        ]
        _ = engine.touchesBegan(pairA, at: 2.0, surfaceSize: surface, cursor: &cursor)
        let rightClick = engine.touchesEnded(pairA, at: 2.15, surfaceSize: surface, cursor: &cursor)
        #expect(
            rightClick.events == [
                .pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
            ]
        )

        let scrollStart = [
            TrackpadTouchSample(id: 4, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 5, location: CGPoint(x: 150, y: 100))
        ]
        let scrollEnd = [
            TrackpadTouchSample(id: 4, location: CGPoint(x: 120, y: 130)),
            TrackpadTouchSample(id: 5, location: CGPoint(x: 170, y: 130))
        ]
        _ = engine.touchesBegan(scrollStart, at: 3.0, surfaceSize: surface, cursor: &cursor)
        let scrollOut = engine.touchesMoved(scrollEnd, at: 3.05, surfaceSize: surface, cursor: &cursor)
        #expect(scrollOut.events == [.scroll(deltaX: 20, deltaY: 30, isPrecise: true)])
    }

    @Test("Hold-1-finger anchor drift without a second finger does not emit mouse-down")
    func holdCueRequiresSecondFingerBeforeStartingDrag() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)

        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 6, location: CGPoint(x: 100, y: 100))],
            at: 4.0,
            surfaceSize: surface,
            cursor: &cursor
        )
        let armed = engine.evaluateHoldTimer(at: 4.35, cursor: &cursor)
        #expect(armed.haptic == .dragCueArmed)
        #expect(cursor.isHoldCueActive)

        let anchorMove = engine.touchesMoved(
            [TrackpadTouchSample(id: 6, location: CGPoint(x: 130, y: 100))],
            at: 4.38,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(cursor.isDragging == false)
        let emittedButtonDown = anchorMove.events.contains { event in
            if case .pointerButton(_, true, _, _) = event {
                return true
            }
            return false
        }
        #expect(emittedButtonDown == false)
    }

    @Test("Lifting the anchor finger clears an armed hold cue so the remaining finger cannot start a drag")
    func liftingAnchorFingerClearsArmedHoldCue() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)

        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 20, location: CGPoint(x: 100, y: 100))],
            at: 5.0,
            surfaceSize: surface,
            cursor: &cursor
        )
        let armed = engine.evaluateHoldTimer(at: 5.35, cursor: &cursor)
        #expect(armed.haptic == .dragCueArmed)
        #expect(cursor.isHoldCueActive)

        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 21, location: CGPoint(x: 180, y: 100))],
            at: 5.40,
            surfaceSize: surface,
            cursor: &cursor
        )
        _ = engine.touchesEnded(
            [TrackpadTouchSample(id: 20, location: CGPoint(x: 100, y: 100))],
            at: 5.42,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(engine.isHoldCueArmed == false)
        #expect(cursor.isHoldCueActive == false)

        let remainingMove = engine.touchesMoved(
            [TrackpadTouchSample(id: 21, location: CGPoint(x: 240, y: 120))],
            at: 5.45,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(cursor.isDragging == false)
        #expect(remainingMove.events.isEmpty)
    }

    @Test("Hold-1-finger haptic cue plus 2nd-finger drag emits exact drag events and clears on lift")
    func trackpadHoldCueAndSecondFingerDrag() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)

        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 6, location: CGPoint(x: 100, y: 100))],
            at: 4.0,
            surfaceSize: surface,
            cursor: &cursor
        )
        let armed = engine.evaluateHoldTimer(at: 4.35, cursor: &cursor)
        #expect(armed.haptic == .dragCueArmed)
        #expect(armed.events.isEmpty)
        #expect(cursor.isHoldCueActive)
        #expect(cursor.isDragging == false)

        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 7, location: CGPoint(x: 180, y: 100))],
            at: 4.40,
            surfaceSize: surface,
            cursor: &cursor
        )
        let dragMove = engine.touchesMoved(
            [TrackpadTouchSample(id: 7, location: CGPoint(x: 220, y: 120))],
            at: 4.45,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(cursor.isDragging)
        #expect(dragMove.events.count == 2)
        #expect(dragMove.events.first == .pointerButton(
            button: .left,
            isDown: true,
            normalizedX: 0.5,
            normalizedY: 0.5
        ))

        let dragEnd = engine.touchesEnded(
            [
                TrackpadTouchSample(id: 6, location: CGPoint(x: 100, y: 100)),
                TrackpadTouchSample(id: 7, location: CGPoint(x: 220, y: 120))
            ],
            at: 4.55,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(cursor.isDragging == false)
        #expect(cursor.isHoldCueActive == false)
        #expect(dragEnd.haptic == .dragEnded)
        if case let .pointerButton(button, isDown, _, _) = dragEnd.events.first {
            #expect(button == .left)
            #expect(isDown == false)
        } else {
            Issue.record("Expected left mouse up on drag end")
        }
    }

    @Test("Three-finger swipes emit Spaces, Mission Control, and App Switcher once per gesture")
    func threeFingerSwipesEmitSystemActions() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = CGSize(width: 400, height: 200)
        let cases = [
            SwipeCase(dx: -64, dy: 0, expected: .spaceRight),
            SwipeCase(dx: 64, dy: 0, expected: .spaceLeft),
            SwipeCase(dx: 0, dy: -64, expected: .missionControl),
            SwipeCase(dx: 0, dy: 64, expected: .appSwitcher)
        ]

        var nextID = 10
        var timestamp = 6.0
        for swipe in cases {
            let ids = [nextID, nextID + 1, nextID + 2]
            nextID += 3
            _ = engine.touchesBegan(
                [
                    TrackpadTouchSample(id: ids[0], location: CGPoint(x: 100, y: 100)),
                    TrackpadTouchSample(id: ids[1], location: CGPoint(x: 140, y: 100)),
                    TrackpadTouchSample(id: ids[2], location: CGPoint(x: 180, y: 100))
                ],
                at: timestamp,
                surfaceSize: surface,
                cursor: &cursor
            )
            let moved = engine.touchesMoved(
                [
                    TrackpadTouchSample(id: ids[0], location: CGPoint(x: 100 + swipe.dx, y: 100 + swipe.dy)),
                    TrackpadTouchSample(id: ids[1], location: CGPoint(x: 140 + swipe.dx, y: 100 + swipe.dy)),
                    TrackpadTouchSample(id: ids[2], location: CGPoint(x: 180 + swipe.dx, y: 100 + swipe.dy))
                ],
                at: timestamp + 0.05,
                surfaceSize: surface,
                cursor: &cursor
            )
            #expect(moved.events == [.systemAction(swipe.expected)])
            _ = engine.touchesEnded(
                [
                    TrackpadTouchSample(id: ids[0], location: CGPoint(x: 100 + swipe.dx, y: 100 + swipe.dy)),
                    TrackpadTouchSample(id: ids[1], location: CGPoint(x: 140 + swipe.dx, y: 100 + swipe.dy)),
                    TrackpadTouchSample(id: ids[2], location: CGPoint(x: 180 + swipe.dx, y: 100 + swipe.dy))
                ],
                at: timestamp + 0.1,
                surfaceSize: surface,
                cursor: &cursor
            )
            timestamp += 1.0
        }
    }

    @Test("Two-finger scroll and three-finger swipe end when a required contact lifts")
    func multiTouchGesturesEndWhenRequiredContactLifts() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)

        let scrollFingers = [
            TrackpadTouchSample(id: 100, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 101, location: CGPoint(x: 150, y: 100))
        ]
        _ = engine.touchesBegan(scrollFingers, at: 10.0, surfaceSize: surface, cursor: &cursor)
        let scrolling = engine.touchesMoved(
            [
                TrackpadTouchSample(id: 100, location: CGPoint(x: 100, y: 130)),
                TrackpadTouchSample(id: 101, location: CGPoint(x: 150, y: 130))
            ],
            at: 10.05,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(scrolling.events == [.scroll(deltaX: 0, deltaY: 30, isPrecise: true)])

        _ = engine.touchesEnded(
            [TrackpadTouchSample(id: 101, location: CGPoint(x: 150, y: 130))],
            at: 10.08,
            surfaceSize: surface,
            cursor: &cursor
        )
        let afterOneLifts = engine.touchesMoved(
            [TrackpadTouchSample(id: 100, location: CGPoint(x: 100, y: 170))],
            at: 10.12,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(afterOneLifts.events.isEmpty)
        _ = engine.touchesEnded(
            [TrackpadTouchSample(id: 100, location: CGPoint(x: 100, y: 170))],
            at: 10.15,
            surfaceSize: surface,
            cursor: &cursor
        )

        let threeFingers = [
            TrackpadTouchSample(id: 110, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 111, location: CGPoint(x: 140, y: 100)),
            TrackpadTouchSample(id: 112, location: CGPoint(x: 180, y: 100))
        ]
        _ = engine.touchesBegan(threeFingers, at: 11.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesEnded(
            [TrackpadTouchSample(id: 112, location: CGPoint(x: 180, y: 100))],
            at: 11.02,
            surfaceSize: surface,
            cursor: &cursor
        )
        let twoRemainingMove = engine.touchesMoved(
            [
                TrackpadTouchSample(id: 110, location: CGPoint(x: 100, y: 20)),
                TrackpadTouchSample(id: 111, location: CGPoint(x: 140, y: 20))
            ],
            at: 11.06,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(twoRemainingMove.events.isEmpty)
    }
}

@Suite("Client Physical Mouse and Physical Keyboard")
struct ClientPhysicalInputTests {
    @Test("Physical pointer classifier distinguishes indirect mouse from direct touch")
    func physicalPointerClassificationEmitsMouseEvents() {
        var cursor = PredictedCursorState()
        #expect(PhysicalPointerClassifier.classify(touchKind: .indirectPointer) == .physicalMouse)
        #expect(PhysicalPointerClassifier.classify(touchKind: .directTouch) == .fingerTrackpad)

        let move = PhysicalPointerClassifier.pointerMoveEvent(
            location: CGPoint(x: 100, y: 50),
            in: CGSize(width: 400, height: 200),
            cursor: &cursor
        )
        #expect(move == .pointerMove(normalizedX: 0.25, normalizedY: 0.25))

        let click = PhysicalPointerClassifier.mouseButtonEvent(button: .right, isDown: true, cursor: cursor)
        #expect(click == .pointerButton(button: .right, isDown: true, normalizedX: 0.25, normalizedY: 0.25))

        var tracker = PhysicalPointerButtonTracker()
        let downEvents = tracker.handleIndirectPointerBegan(
            location: CGPoint(x: 200, y: 100),
            in: CGSize(width: 400, height: 200),
            buttons: [.left, .right],
            cursor: &cursor
        )
        #expect(tracker.heldButtons == [.left, .right])
        #expect(
            downEvents == [
                .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
            ]
        )

        let releasedOnBlur = tracker.releaseAllHeldButtons(cursor: cursor)
        #expect(tracker.heldButtons.isEmpty)
        #expect(
            releasedOnBlur == [
                .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5),
                .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
            ]
        )
    }

    @MainActor
    @Test("Trackpad scroll gesture recognizer excludes touch types so mouse drags are not cancelled")
    func indirectScrollRecognizerExcludesAllTouchTypes() throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        let view = TrackpadControlUIView(store: store)
        let pan = try #require(view.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first)
        #expect(pan.allowedScrollTypesMask == .all)
        #expect(pan.allowedTouchTypes.isEmpty)
    }

    @Test("Physical keyboard releases keys on blur and updates Input Check [control:client-keyboard-blur-release]")
    func physicalKeyboardBlurReleasesHeldKeysAndPausesForwarding() {
        var forwarder = PhysicalKeyboardForwarder()

        let downA = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [.command])
        let downSpace = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x2C, modifiers: [.command])
        #expect(downA == [.key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: [.command])])
        #expect(downSpace == [.key(scancode: MacKeycodeMap.space, isDown: true, modifiers: [.command])])
        #expect(forwarder.heldScancodes == [MacKeycodeMap.keyA, MacKeycodeMap.space])
        #expect(forwarder.counters.keysPressedCount == 2)

        let released = forwarder.pauseAndReleaseAll(reason: .workspaceBlurred)
        #expect(forwarder.isForwardingPaused)
        #expect(forwarder.heldScancodes.isEmpty)
        #expect(forwarder.activeModifiers.isEmpty)
        #expect(
            released == [
                .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: []),
                .key(scancode: MacKeycodeMap.space, isDown: false, modifiers: [])
            ]
        )
        #expect(forwarder.counters.syntheticReleasesCount == 2)

        let ignoredWhilePaused = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        #expect(ignoredWhilePaused.isEmpty)
        #expect(forwarder.heldScancodes.isEmpty)

        forwarder.resumeForwarding()
        #expect(forwarder.isForwardingPaused == false)
        let resumedDown = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x28, modifiers: [])
        #expect(resumedDown == [.key(scancode: MacKeycodeMap.returnKey, isDown: true, modifiers: [])])
        let resumedUp = forwarder.handlePhysicalKeyUp(hidUsageCode: 0x28, modifiers: [])
        #expect(resumedUp == [.key(scancode: MacKeycodeMap.returnKey, isDown: false, modifiers: [])])
        #expect(forwarder.heldScancodes.isEmpty)
        #expect(forwarder.counters.keysReleasedCount == 1)
    }

    @MainActor
    @Test("On-screen Mac keyboard applies sticky modifiers, digits, and symbol keys")
    func onScreenMacKeyboardAppliesOneShotModifiers() throws {
        var forwarder = PhysicalKeyboardForwarder()
        forwarder.toggleOnScreenModifier(.command)
        #expect(forwarder.onScreenModifiers == [.command])

        let events = forwarder.tapOnScreenKey(scancode: MacKeycodeMap.keyC)
        #expect(
            events == [
                .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command]),
                .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: [])
            ]
        )
        #expect(forwarder.onScreenModifiers.isEmpty)
        #expect(forwarder.heldScancodes.isEmpty)

        let symbolLabels = Set(MacKeyboardView.symbolLayerKeys.map(\.label))
        for required in ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "/", ":", "@", "-", "_", "?", "!"] {
            #expect(symbolLabels.contains(required))
        }
        let atKey = try #require(MacKeyboardView.symbolLayerKeys.first { $0.label == "@" })
        let atEvents = forwarder.tapOnScreenKey(scancode: atKey.scancode, extraModifiers: atKey.extraModifiers)
        #expect(
            atEvents == [
                .key(scancode: 0x13, isDown: true, modifiers: [.shift]),
                .key(scancode: 0x13, isDown: false, modifiers: [])
            ]
        )
    }

    @MainActor
    @Test("On-screen MacKeyboardView fits within 320 pt and 370 pt widths with usable button frames")
    func macKeyboardFitsWithinPortraitWidth() throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for containerWidth in [CGFloat(320), CGFloat(370)] {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: containerWidth, height: 320)
            let host = UIHostingController(rootView: MacKeyboardView(store: store))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            defer {
                window.rootViewController = nil
                window.isHidden = true
            }

            let fitting = host.sizeThatFits(in: CGSize(width: containerWidth, height: 320))
            #expect(fitting.width <= containerWidth + 1)

            let rootView = try #require(host.view)
            let buttonFrames = Self.collectAccessibilityFrames(in: rootView)
            let minimumWidths: [String: CGFloat] = [
                "123": 38, "Space": 56, "⏎": 38, "←": 28, "↓": 28, "↑": 28, "→": 28
            ]
            for (label, minWidth) in minimumWidths {
                let frame = try #require(buttonFrames[label])
                #expect(frame.width >= minWidth)
                #expect(frame.minX >= -1)
                #expect(frame.maxX <= containerWidth + 1)
            }
        }
    }

    @MainActor
    private static func collectAccessibilityFrames(in object: Any) -> [String: CGRect] {
        var frames: [String: CGRect] = [:]
        if let accessible = object as? NSObject,
           let label = accessible.accessibilityLabel,
           !label.isEmpty,
           accessible.accessibilityFrame.width > 0 {
            frames[label] = accessible.accessibilityFrame
        }
        if let view = object as? UIView {
            if let elements = view.accessibilityElements {
                for element in elements {
                    frames.merge(collectAccessibilityFrames(in: element)) { current, _ in current }
                }
            }
            for subview in view.subviews {
                frames.merge(collectAccessibilityFrames(in: subview)) { current, _ in current }
            }
        }
        return frames
    }
}
