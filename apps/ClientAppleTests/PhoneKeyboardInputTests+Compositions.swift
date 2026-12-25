import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension PhoneKeyboardInputTests {
    @Test("Text from before a modifier goes out without it, and the modifier stays [control:phone-keyboard-old-text]")
    func oldTextDoesNotUseTheModifier() async throws {
        try await withPhone { phone in
            phone.input.type("한")
            phone.store.toggleOnScreenModifier(.command)
            #expect(await phone.events() == [.typedText("한")])
            phone.input.type("c")
            #expect(await phone.events().dropFirst().first
                == .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command]))
        }
    }

    @Test("A click with Command keeps Command after an open composition [control:phone-keyboard-old-text-click]")
    func commandClickAfterAComposition() async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            phone.store.toggleOnScreenModifier(.command)
            let click = InputEvent.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
            phone.store.enqueueInputEvents([click])
            #expect(await phone.events().prefix(3) == [
                .typedText("ni"),
                .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
                click
            ])
        }
    }

    @Test("A held Shift does not change a composition from before it [control:phone-keyboard-old-text-shift]")
    func heldShiftKeepsTheOldLetters() async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            phone.store.beginHeldOnScreenModifier(.shift)
            #expect(await phone.typedText() == "ni")
        }
    }

    @Test("A composition stays open while Shift is active [control:phone-keyboard-shift-composition]")
    func shiftKeepsTheComposition() async throws {
        try await withPhone { phone in
            phone.store.toggleOnScreenModifier(.shift)
            phone.input.compose("ni")
            #expect(phone.store.screenState.composition == "ni")
            phone.input.insertText("你")
            #expect(await phone.typedText() == "你")

            phone.store.toggleOnScreenModifier(.shift)
            phone.input.type("하")
            #expect(phone.store.screenState.composition == "하")
        }
    }

    @Test(
        "An open composition reaches the Mac before the phone leaves the text [control:phone-keyboard-commit-on-leave]",
        arguments: Leave.allCases
    )
    func compositionIsSentBeforeThePhoneLeaves(leave: Leave) async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            switch leave {
            case .windowsSheet:
                phone.store.finishPhoneText()
                phone.store.displayFocusState.isDisplayFocusSheetPresented = true
            case .hardwareKeyboard:
                phone.store.hardwareKeyboardChanged(isConnected: true)
            case .inactiveApp:
                phone.store.applyScenePhaseChangeSynchronously(.inactive)
            case .menuCommand:
                try await phone.store.runMenuCommand(MenuCommandName(
                    app: FrontmostAppBundleID("com.example.editor"),
                    path: ["File", "Save"]
                ))
            }
            #expect(await phone.typedText() == "ni")
            #expect(phone.input.text == PhoneKeyboardText.neutralStart)
        }
    }

    @Test("App Lock gets no time to drop the last text [control:phone-keyboard-app-lock]")
    func appLockKeepsTheLastText() async throws {
        let lock = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        try await withPhone(lockController: lock) { phone in
            phone.input.compose("ni")
            phone.store.applyScenePhaseChangeSynchronously(.inactive)
            #expect(phone.store.faceIDLockController.isLocked)
            #expect(await phone.typedText() == "ni")
        }
    }

    @Test("A correction arrives complete when a sheet opens at that moment [control:phone-keyboard-whole-correction]")
    func correctionStaysTogether() async throws {
        try await withPhone(pauseFirstInput: true) { phone in
            phone.input.insertText("teh")
            await phone.transport.waitUntilFirstInputPaused()
            phone.input.replaceLast(2, with: "he")
            phone.store.displayFocusState.isDisplayFocusSheetPresented = true
            await phone.transport.resumeFirstInput()
            #expect(await phone.keys() == [MacKeycodeMap.deleteBackward, MacKeycodeMap.deleteBackward])
            #expect(await phone.typedText() == "tehhe")
        }
    }

    @Test("Dictated text ends the phone text, and no correction reaches over it [control:phone-keyboard-dictated-text]")
    func dictatedTextEndsThePhoneText() async throws {
        try await withPhone { phone in
            phone.input.insertText("teh")
            phone.input.compose("ni")
            await phone.store.dispatchDictatedInput(
                .dictatedText("hello"),
                dictationEpoch: phone.store.productivity.dictationEpoch
            )
            #expect(await phone.events() == [.typedText("teh"), .typedText("ni"), .dictatedText("hello")])
            #expect(phone.input.text == PhoneKeyboardText.neutralStart)
        }
    }

    @Test("A change of the keyboard keeps a locked drag [control:drag-lock-keyboard-swap]")
    func swapKeepsTheLockedDrag() async throws {
        try await withPhone { phone in
            let store = phone.store
            #expect(store.lockDrag())
            let samples = [CGFloat(100), 160].map { [TrackpadTouchSample(id: 1, location: CGPoint(x: $0, y: 100))] }
            _ = store.trackpadEngine.touchesBegan(samples[0], at: 0, cursor: &store.cursorState)
            store.enqueueTrackpadOutput(store.trackpadEngine.touchesMoved(
                samples[1],
                at: 0.1,
                surface: store.pointerSurface(in: CGRect(x: 0, y: 0, width: 400, height: 400)),
                cursor: &store.cursorState
            ))
            for keyboard in [KeyboardKind.mac, .phone] {
                store.swapKeyboard(to: keyboard)
                phone.sync()
            }
            #expect(phone.input.isFirstResponder)
            #expect(store.dragLock == .locked)
            #expect(await phone.events().allSatisfy {
                if case .pointerButton(_, isDown: false, _, _) = $0 { false } else { true }
            })
        }
    }

    enum Leave: CaseIterable {
        case windowsSheet
        case hardwareKeyboard
        case inactiveApp
        case menuCommand
    }
}
