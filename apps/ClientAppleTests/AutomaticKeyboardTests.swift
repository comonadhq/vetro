import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Automatic Keyboard", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct AutomaticKeyboardTests {
    @Test("A Mac text field opens the last keyboard, and its end brings the old form back [control:auto-keyboard-open]")
    func fieldOpensTheLastKeyboard() async throws {
        try await withMac { store in
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            #expect(store.screenSetup == ScreenSetup(
                model: .touch, view: .full, isKeyboardShown: true, keyboard: .phone
            ))
            store.handleIncomingTextFocus(nil)
            #expect(await becomes(false, store))
        }
    }

    @Test("A move from field to field keeps the keyboard open")
    func nextFieldKeepsTheKeyboard() async throws {
        try await withMac { store in
            store.keyboardFollow.delays.close = .milliseconds(200)
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            store.handleIncomingTextFocus(nil)
            store.handleIncomingTextFocus(field(2))
            await store.keyboardFollow.settling?.value
            try await Task.sleep(for: .milliseconds(250))
            #expect(store.screenSetup.isKeyboardShown)
        }
    }

    @Test("A keyboard that the person closed stays closed until the next field [control:auto-keyboard-closed-by-hand]")
    func closedKeyboardStaysClosed() async throws {
        try await withMac { store in
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            store.selectScreenTool(.keyboard)
            store.settleKeyboard()
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)

            store.handleIncomingTextFocus(field(2))
            #expect(await becomes(true, store))
        }
    }

    @Test(
        "Nothing changes by itself without the setting or with a hardware keyboard [control:auto-keyboard-off]",
        arguments: [true, false]
    )
    func nothingChangesByItself(hasHardwareKeyboard: Bool) async throws {
        try await withMac { store in
            if hasHardwareKeyboard {
                store.hardwareKeyboardChanged(isConnected: true)
            } else {
                store.setAutomaticKeyboard(false)
            }
            store.handleIncomingTextFocus(field(1))
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)
        }
    }

    @Test("A password field and a field from before the Session open nothing [control:auto-keyboard-refused]")
    func refusedFieldOpensNothing() async throws {
        try await withMac(firstField: 7) { store in
            store.hardwareKeyboardChanged(isConnected: true)
            store.hardwareKeyboardChanged(isConnected: false)
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)

            store.handleIncomingInputBlock(.passwordField)
            store.handleIncomingTextFocus(field(8))
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)
        }
    }

    @Test("The keyboard waits until the finger is up [control:auto-keyboard-finger]")
    func keyboardWaitsForTheFinger() async throws {
        try await withMac { store in
            let finger = TrackpadTouchSample(id: 1, location: CGPoint(x: 40, y: 40))
            _ = store.pictureTouchEngine.touchesBegan(
                [finger], at: 0, containerSize: CGSize(width: 320, height: 180), cursor: &store.cursorState
            )
            store.handleIncomingTextFocus(field(1))
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)

            _ = store.pictureTouchEngine.cancelActiveTouches(cursor: &store.cursorState)
            #expect(await becomes(true, store))
        }
    }

    @Test(
        "After a mouse or a keyboard, the keyboard returns only for a field [control:auto-keyboard-after-hardware]",
        arguments: [true, false], [true, false]
    )
    func hardwareLeavesNoKeyboardBehind(hasField: Bool, isMouse: Bool) async throws {
        try await withMac { store in
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            store.hardwareChanged(hasInput: true, hasKeyboard: !isMouse, isPad: true)
            #expect(!store.screenSetup.isKeyboardShown)
            if !hasField {
                store.handleIncomingTextFocus(nil)
            }
            await store.keyboardFollow.settling?.value

            store.hardwareChanged(hasInput: false, hasKeyboard: false, isPad: true)
            await store.keyboardFollow.settling?.value
            #expect(store.screenSetup.isKeyboardShown == hasField)
        }
    }

    @Test("An iPhone closes the keyboard of an old field after a hardware keyboard [control:auto-keyboard-old-field]")
    func phoneClosesTheKeyboardAfterHardware() async throws {
        try await withMac { store in
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            store.hardwareKeyboardChanged(isConnected: true)
            store.handleIncomingTextFocus(nil)
            await store.keyboardFollow.settling?.value
            store.hardwareKeyboardChanged(isConnected: false)
            #expect(await becomes(false, store))
        }
    }

    @Test("A text field of a game opens no keyboard over the gamepad [control:auto-keyboard-gamepad]")
    func gameFieldOpensNoKeyboard() async throws {
        try await withMac { store in
            store.setGamepad(isOn: true)
            store.handleIncomingTextFocus(field(1))
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)

            store.setGamepad(isOn: false)
            #expect(await becomes(true, store))
        }
    }

    enum Hand: CaseIterable {
        case clickKey
        case mouseButton
        case macKey
        case toolFan
        case keyboardPull
        case dragLock
        case pencil
        case simulatorFinger
    }

    @Test(
        "The keyboard stays while a button, a key or the tools are in use [control:auto-keyboard-busy-hand]",
        arguments: Hand.allCases
    )
    func keyboardWaitsForTheHand(hand: Hand) async throws {
        try await withMac { store in
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            let keys = KeyboardTouchController(store: store, feedback: SystemKeyFeedbackPlayer.shared)
            hold(hand, isDown: true, keys: keys, on: store)
            store.handleIncomingTextFocus(nil)
            await store.keyboardFollow.settling?.value
            #expect(store.screenSetup.isKeyboardShown)

            hold(hand, isDown: false, keys: keys, on: store)
            #expect(await becomes(false, store))
        }
    }

    private func hold(_ hand: Hand, isDown: Bool, keys: KeyboardTouchController, on store: WorkspaceStore) {
        switch hand {
        case .clickKey:
            _ = isDown
                ? store.trackpadEngine.pressButton(cursor: &store.cursorState)
                : store.trackpadEngine.releaseButton(cursor: &store.cursorState)
        case .mouseButton:
            let size = CGSize(width: 320, height: 180)
            _ = isDown
                ? store.physicalPointerTracker.handleIndirectPointerBegan(
                    location: .zero, in: size, buttons: [.left], cursor: &store.cursorState
                )
                : store.physicalPointerTracker.handleIndirectPointerEnded(
                    location: .zero, in: size, remainingButtons: [], cursor: &store.cursorState
                )
        case .toolFan:
            store.toolFanChanged(isOpen: isDown)
        case .keyboardPull:
            store.keyboardPulled(isDown: isDown)
        case .dragLock:
            #expect(isDown ? store.lockDrag() : store.dropLockedItem())
        case .pencil:
            let tip = PencilSample(point: TouchPoint(x: 0.5, y: 0.5), pressure: 0.5, altitudeAngle: 1, azimuthAngle: 0)
            store.usePencil { isDown ? $0.began([tip]) : $0.ended([tip]) }
        case .simulatorFinger:
            let finger = SimulatorFingerEngine.Finger(id: 1, place: .zero, point: TouchPoint(x: 0.5, y: 0.5))
            if isDown {
                store.simulatorFingersBegan([finger])
            } else {
                store.simulatorFingersEnded([finger])
            }
        case .macKey:
            let placement = KeyboardPlacement(
                arrangement: .row,
                panels: [CGRect(x: 0, y: 0, width: 402, height: 46)]
            )
            if isDown {
                #expect(keys.began(id: 1, at: CGPoint(x: 20, y: 20), on: placement, at: 0) != nil)
            } else {
                keys.ended(id: 1, isOnKey: true, at: 0)
            }
        }
    }

    @Test("The keyboard does not open before the time of a double tap is over [control:auto-keyboard-second-tap]")
    func keyboardWaitsForTheSecondTap() async throws {
        try await withMac { store in
            store.keyboardFollow.delays.secondTap = .milliseconds(400)
            let start = ContinuousClock.now
            store.macKeysChanged(isDown: true)
            store.macKeysChanged(isDown: false)
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            #expect(ContinuousClock.now - start >= .milliseconds(400))
            #expect(KeyboardFollowRuntime.Delays().secondTap == .milliseconds(500))
        }
    }

    @Test("A second touch during the wait starts the wait again [control:auto-keyboard-second-touch]")
    func secondTouchStartsTheWaitAgain() async throws {
        try await withMac { store in
            store.keyboardFollow.delays.secondTap = .seconds(1)
            store.macKeysChanged(isDown: true)
            store.macKeysChanged(isDown: false)
            store.handleIncomingTextFocus(field(1))
            try await Task.sleep(for: .milliseconds(100))
            #expect(!store.screenSetup.isKeyboardShown)
            let start = ContinuousClock.now
            store.macKeysChanged(isDown: true)
            store.macKeysChanged(isDown: false)
            await store.keyboardFollow.settling?.value
            #expect(store.screenSetup.isKeyboardShown)
            #expect(ContinuousClock.now - start >= .seconds(1))
        }
    }

    @Test("A keyboard that opened by itself is not the start of the next Session [control:auto-keyboard-not-saved]")
    func automaticKeyboardIsNotSaved() async throws {
        try await withMac { store in
            let mac = try #require(store.activeConnectedHostPublicKeyHex)
            store.handleIncomingTextFocus(field(1))
            #expect(await becomes(true, store))
            store.swapKeyboard(to: .mac)
            let saved = ScreenSetupPreference.load(hostKey: mac, from: store.productivityConfig.toolbarDefaults)
            #expect(saved == ScreenSetup(model: .touch, view: .full, isKeyboardShown: false, keyboard: .mac))
        }
    }

    @Test(
        "The picture follows the text cursor while a person types, and then the pointer [control:text-cursor-visible]"
    )
    func pictureFollowsTheTextCursor() async throws {
        try await withMac { store in
            let revision = try #require(store.readyInputSurfaceRevision)
            let place = try TextCursorPlace(surfaceRevision: revision, left: 0.4, top: 0.86, right: 0.6, bottom: 0.9)
            store.handleIncomingTextFocus(TextFocus(field: 1, isOneLine: true, cursor: place))
            #expect(await becomes(true, store))
            #expect(store.pictureAnchor == CGPoint(x: 0.5, y: CGFloat(Float(0.9))))

            let size = CGSize(width: 874, height: 402)
            store.keepPointer(
                in: 48 ... 116, videoSize: size, containerSize: size, hasOnlyMoved: false, isAnimated: false
            )
            #expect(abs(402 * 0.9 - store.cursorState.pictureLift - 116) < 0.01)

            store.cursorState.applyAbsolutePosition(normalizedX: 0.2, normalizedY: 0.2, isFromMouse: false)
            #expect(store.pictureAnchor == nil)

            let old = try TextCursorPlace(surfaceRevision: revision + 1, left: 0, top: 0, right: 0, bottom: 0)
            store.handleIncomingTextFocus(TextFocus(field: 2, isOneLine: true, cursor: old))
            #expect(store.pictureAnchor == nil)
        }
    }

    @Test("An enlarged picture shows the part with the text cursor")
    func zoomShowsTheTextCursor() {
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.1, y: 0.1), zoomScale: 4)
        cursor.show(CGPoint(x: 0.9, y: 0.9))
        #expect(cursor.viewportOffset.x <= 0.9 && cursor.viewportOffset.x + 0.25 >= 0.9)
        #expect(cursor.viewportOffset.y <= 0.9 && cursor.viewportOffset.y + 0.25 >= 0.9)
        #expect(cursor.normalizedPosition == CGPoint(x: 0.1, y: 0.1))
    }

    private func field(_ number: UInt32) -> TextFocus {
        TextFocus(field: number, isOneLine: true, cursor: nil)
    }

    private func becomes(_ isShown: Bool, _ store: WorkspaceStore) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while store.screenSetup.isKeyboardShown != isShown, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return store.screenSetup.isKeyboardShown == isShown
    }

    private func withMac(
        firstField: UInt32? = nil,
        _ body: @MainActor (WorkspaceStore) async throws -> Void
    ) async throws {
        let suite = "vetro.test.automatic-keyboard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        store.keyboardFollow.delays = KeyboardFollowRuntime.Delays(
            close: .milliseconds(10),
            afterLift: .milliseconds(10),
            secondTap: .milliseconds(10)
        )
        store.hardwareKeyboardChanged(isConnected: false)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false, keyboard: .phone))
        store.handleIncomingTextFocus(firstField.map(field))
        try await body(store)
        await store.disconnect(reason: "test complete")
    }
}
