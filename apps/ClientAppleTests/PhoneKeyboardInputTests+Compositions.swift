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
                == .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command], names: .usLabel))
        }
    }

    @Test(
        "A click with Command keeps Command after an open composition [control:phone-keyboard-old-text-click]",
        arguments: FullRun.isOn ? PhoneKeyboardInputTests.presses : Array(PhoneKeyboardInputTests.presses.prefix(1))
    )
    func commandClickAfterAComposition(click: InputEvent) async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            phone.store.toggleOnScreenModifier(.command)
            phone.store.enqueueInputEvents([click])
            #expect(await phone.events().prefix(3) == [
                .typedText("ni"),
                .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
                click
            ])
        }
    }

    @Test("The gamepad closes the phone keyboard and sends an open word first [control:phone-keyboard-gamepad]")
    func gamepadClosesTheKeyboard() async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            phone.store.setGamepad(isOn: true)
            #expect(await phone.typedText() == "ni")
            #expect(phone.store.shownKeyboard == nil)
            #expect(!phone.store.isPhoneKeyboardOpen)
            phone.sync()
            #expect(!phone.input.isFirstResponder)

            phone.store.setGamepad(isOn: false)
            #expect(phone.store.isPhoneKeyboardOpen)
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
            case .approvalPanel:
                let request = try ApprovalRequest.sample()
                phone.store.applyApprovalControl(.approvalRequest(request))
                phone.store.openApproval(request.id)
                #expect(phone.store.isApprovalPanelOpen)
            case .jobPanel:
                let (job, choices) = (UUID(), DialogChoices.openOnly(.needsMore))
                let dialog = try JobDialog(id: UUID(), title: "Replace?", message: "", choices: choices)
                phone.store.jobs.board.follow(job)
                try phone.store.applyJobControl(.jobState(JobState(
                    id: job, app: "Film", title: "", phase: .asks(dialog)
                )))
                phone.store.openJobQuestion()
                #expect(phone.store.isJobPanelOpen)
            case .askPanel:
                let id = UUID()
                phone.store.ask.id = id
                phone.store.ask.state = .looking
                try phone.store.applyAskControl(.askState(id: id, .needsText(.sample("Search", kind: .field))))
                #expect(phone.store.isAskPanelOpen)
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
            #expect(await phone.typedText() == "ni")
            phone.store.applyScenePhaseChangeSynchronously(.background)
            #expect(phone.store.faceIDLockController.isLocked)
            #expect(phone.input.text == PhoneKeyboardText.neutralStart)
        }
    }

    @Test("Open tools send the open composition, and then no key goes to the Mac [control:tools-open-no-key]")
    func openToolsStopTheKeys() async throws {
        try await withPhone { phone in
            phone.input.compose("ni")
            phone.store.toolFanChanged(isOpen: true)
            #expect(await phone.typedText() == "ni")

            phone.input.insertText("a")
            phone.input.deleteBackward()
            phone.input.beginFloatingCursor(at: CGPoint(x: 100, y: 100))
            phone.input.updateFloatingCursor(at: CGPoint(x: 119, y: 100))
            phone.input.endFloatingCursor()
            phone.store.toggleOnScreenModifier(.command)
            phone.input.type("c")
            phone.store.toggleOnScreenModifier(.command)
            #expect(phone.store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []) == nil)
            #expect(await phone.events() == [.typedText("ni")])

            phone.store.toolFanChanged(isOpen: false)
            phone.input.insertText("b")
            #expect(await phone.typedText() == "nib")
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
            #expect(await phone.events() == [.typedText("teh"), .typedText("he", deleting: 2)])
        }
    }

    @Test("One correction is one event with its Deletes and its text [control:phone-keyboard-one-event]")
    func correctionIsOneEvent() async throws {
        try await withPhone { phone in
            phone.input.insertText("teh")
            phone.input.replaceLast(2, with: "he ")
            phone.input.replaceLast(4, with: "")
            #expect(await phone.events() == [
                .typedText("teh"),
                .typedText("he ", deleting: 2),
                .typedText("", deleting: 4)
            ])
        }
    }

    @Test("A correction above the limit keeps its order and its whole text [control:phone-keyboard-long-correction]")
    func longCorrectionKeepsItsText() async throws {
        try await withPhone { phone in
            let most = InputEvent.maxTypedDeletes
            let text = String(repeating: "a", count: InputEvent.maxDictatedBytes)
            #expect(phone.store.typeOnPhone([.delete(count: Int(most))]))
            #expect(phone.store.typeOnPhone([.delete(count: 2 * Int(most) + 5), .type(text + "b")]))
            #expect(await phone.events() == [
                .typedText("", deleting: most),
                .typedText("", deleting: most),
                .typedText("", deleting: most),
                .typedText(text, deleting: 5),
                .typedText("b")
            ])
        }
    }

    @Test(
        "A Korean syllable that grows after a pause is on the Mac one time [control:phone-keyboard-slow-syllable]",
        arguments: [
            (true, [InputEvent.typedText("\u{202F}"), .typedText("", deleting: 2)]),
            (false, [true, false].map { InputEvent.key(scancode: 51, isDown: $0, modifiers: []) })
        ]
    )
    func slowSyllableIsThereOneTime(hasCompletion: Bool, change: [InputEvent]) async throws {
        try await withPhone { phone in
            #expect(phone.input.syllablePause == .milliseconds(600))
            phone.input.syllablePause = .milliseconds(40)
            phone.store.handleIncomingTextFocus(oneLine(hasCompletion: false))
            phone.input.insertText("네")
            #expect(phone.store.screenState.composition == "네")
            try await waitForClientCondition(label: "the pause after a syllable") {
                phone.store.screenState.composition.isEmpty
            }
            phone.store.handleIncomingTextFocus(oneLine(hasCompletion: hasCompletion))
            phone.input.replaceLast(1, with: "넹")
            phone.input.replaceLast(1, with: "네이")
            #expect(phone.store.screenState.composition == "이")
            #expect(await phone.events() == [.typedText("네")] + change + [.typedText("네")])
        }
    }

    @Test(
        "A Delete of a whole word also removes a completion, and nothing else [control:phone-keyboard-delete-word]",
        arguments: [
            (true, [InputEvent.typedText("\u{202F}"), .typedText("", deleting: 6)]),
            (false, [InputEvent.typedText("", deleting: 5)])
        ]
    )
    func deletedWordTakesTheCompletionWithIt(hasCompletion: Bool, change: [InputEvent]) async throws {
        try await withPhone { phone in
            phone.store.handleIncomingTextFocus(oneLine(hasCompletion: hasCompletion))
            phone.input.insertText("hello")
            phone.input.replaceLast(5, with: "")
            #expect(await phone.events() == [.typedText("hello")] + change)
        }
    }

    private func oneLine(hasCompletion: Bool) -> TextFocus {
        TextFocus(field: 2, isOneLine: true, hasSelection: hasCompletion, cursor: nil)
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
            phone.input.hasHideKey = true
            _ = phone.input.resignFirstResponder()
            phone.sync()
            #expect(store.shownKeyboard == nil)
            #expect(phone.responder.isFirstResponder)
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
        case approvalPanel
        case jobPanel
        case askPanel
    }
}
