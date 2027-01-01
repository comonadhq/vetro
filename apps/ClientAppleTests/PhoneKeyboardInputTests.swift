import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("Phone Keyboard Input", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct PhoneKeyboardInputTests {
    @Test("Typed letters, accents and emoji reach the Mac exactly [control:phone-keyboard-exact-text]")
    func typedTextIsExact() async throws {
        try await withPhone { phone in
            for character in "naïve café 😀" {
                phone.input.insertText(String(character))
            }
            #expect(await phone.typedText() == "naïve café 😀")
            #expect(await phone.keys().isEmpty)
        }
    }

    @Test(
        "Marked text goes to the Mac one time, when the person commits it [control:phone-keyboard-marked-text]",
        arguments: [("ni", "nihao", "你好")]
    )
    func markedTextGoesOneTime(first: String, second: String, committed: String) async throws {
        try await withPhone { phone in
            phone.input.setMarkedText(first, selectedRange: NSRange(location: first.utf16.count, length: 0))
            phone.input.setMarkedText(second, selectedRange: NSRange(location: second.utf16.count, length: 0))
            #expect(await phone.events().isEmpty)
            #expect(phone.store.screenState.composition == second)

            phone.input.insertText(committed)
            #expect(await phone.events() == [.typedText(committed)])
            #expect(phone.store.screenState.composition.isEmpty)

            phone.input.setMarkedText(first, selectedRange: NSRange(location: 0, length: 0))
            phone.input.unmarkText()
            #expect(await phone.typedText() == committed + first)
        }
    }

    @Test("A press on the Mac ends the composition before the press [control:phone-keyboard-commit-before-click]")
    func pressEndsTheCompositionFirst() async throws {
        try await withPhone { phone in
            var sent: [InputEvent] = []
            for press in Self.presses {
                phone.input.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
                phone.store.enqueueInputEvents([press])
                sent += [.typedText("ni"), press]
                #expect(await phone.events() == sent)
                #expect(phone.input.markedTextRange == nil)
            }
        }
    }

    @Test("Return, Delete and the arrows stay key presses [control:phone-keyboard-key-presses]")
    func keysStayKeyPresses() async throws {
        try await withPhone { phone in
            phone.input.deleteBackward()
            phone.input.insertText("a")
            phone.input.insertText("\n")
            phone.input.beginFloatingCursor(at: CGPoint(x: 100, y: 100))
            phone.input.updateFloatingCursor(at: CGPoint(x: 119, y: 100))
            phone.input.updateFloatingCursor(at: CGPoint(x: 110, y: 77))
            phone.input.endFloatingCursor()
            #expect(await phone.keys() == [
                MacKeycodeMap.deleteBackward, MacKeycodeMap.returnKey,
                MacKeycodeMap.rightArrow, MacKeycodeMap.rightArrow,
                MacKeycodeMap.leftArrow, MacKeycodeMap.upArrow
            ])
            #expect(await phone.typedText() == "a")
        }
    }

    @Test("A tapped Command makes a shortcut from the next letter [control:phone-keyboard-shortcut]")
    func tappedCommandMakesAShortcut() async throws {
        try await withPhone { phone in
            phone.store.toggleOnScreenModifier(.command)
            phone.input.type("C")
            phone.input.type("c")
            #expect(await phone.events() == [
                .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command], names: .usLabel),
                .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: [], names: .usLabel),
                .typedText("c")
            ])
        }
    }

    @Test("Command with Return or Space reaches the Mac [control:phone-keyboard-shortcut-space]")
    func commandWithReturnOrSpace() async throws {
        try await withPhone { phone in
            var sent: [InputEvent] = []
            for (text, scancode) in [("\n", MacKeycodeMap.returnKey), (" ", MacKeycodeMap.space)] {
                phone.store.toggleOnScreenModifier(.command)
                phone.input.type(text)
                sent += [
                    .key(scancode: scancode, isDown: true, modifiers: [.command]),
                    .key(scancode: scancode, isDown: false, modifiers: [])
                ]
                #expect(await phone.events() == sent)
            }
        }
    }

    @Test(
        "Option and Delete give one key press, and the phone forgets the old text [control:phone-keyboard-word-delete]"
    )
    func optionDeleteStartsAgain() async throws {
        try await withPhone { phone in
            phone.input.type("teh")
            phone.store.toggleOnScreenModifier(.option)
            phone.input.type("ab")
            phone.store.toggleOnScreenModifier(.option)
            let sentBefore = await phone.events().count
            phone.input.deleteBackward()
            #expect(phone.input.text == PhoneKeyboardText.neutralStart)
            #expect(await phone.events().dropFirst(sentBefore) == [
                .key(scancode: MacKeycodeMap.deleteBackward, isDown: true, modifiers: [.option]),
                .key(scancode: MacKeycodeMap.deleteBackward, isDown: false, modifiers: [])
            ])
        }
    }

    @Test(
        "A changed letter goes over the completion of a field with one line [control:phone-keyboard-completion]",
        arguments: [
            (true, [InputEvent.typedText("\u{202F}"), InputEvent.typedText("đ", deleting: 2)]),
            (false, [InputEvent.typedText("đ", deleting: 1)])
        ]
    )
    func changedLetterReplacesTheCompletion(isOneLine: Bool, change: [InputEvent]) async throws {
        try await withPhone { phone in
            phone.store.handleIncomingTextFocus(TextFocus(field: 2, isOneLine: isOneLine, cursor: nil))
            phone.input.insertText("d")
            phone.input.replaceLast(1, with: "đ")
            #expect(await phone.events() == [.typedText("d")] + change)

            phone.input.deleteBackward()
            #expect(await phone.keys() == [MacKeycodeMap.deleteBackward])
        }
    }

    @Test("Two spaces stay two spaces in a code editor [control:phone-keyboard-two-spaces]")
    func twoSpacesStayInCode() async throws {
        try await withPhone { phone in
            try phone.store.handleIncomingFrontmostApp(FrontmostAppBundleID("com.apple.Terminal"))
            phone.input.type("a ")
            let space = NSRange(location: phone.input.text.utf16.count - 1, length: 1)
            #expect(!phone.input.textView(phone.input, shouldChangeTextIn: space, replacementText: ". "))
            #expect(await phone.typedText() == "a  ")

            phone.input.deleteBackward()
            phone.input.deleteBackward()
            phone.input.type(". ")
            #expect(phone.input.text == PhoneKeyboardText.neutralStart + "a. ")
            phone.input.deleteBackward()
            phone.input.deleteBackward()
            let end = NSRange(location: phone.input.text.utf16.count, length: 0)
            #expect(!phone.input.textView(phone.input, shouldChangeTextIn: end, replacementText: ". "))
            #expect(phone.input.text == PhoneKeyboardText.neutralStart + "a  ")
        }
    }

    @Test("A long paste keeps its line breaks and its order [control:phone-keyboard-long-text]")
    func longPasteKeepsItsOrder() async throws {
        try await withPhone { phone in
            let text = (1 ... 900).map { "line \($0) 😀" }.joined(separator: "\r\n") + "\n"
            #expect(phone.store.typeOnPhone([.type(text)]))
            let events = await phone.events()
            #expect(events.count > 1)
            #expect(await phone.typedText() == text.replacingOccurrences(of: "\r\n", with: "\n"))
            #expect(await phone.keys().isEmpty)
        }
    }

    @Test("A Mac that refuses input gets no text, and the phone says why [control:phone-keyboard-refused]")
    func refusedTextStaysOnThePhone() async throws {
        try await withPhone { phone in
            for reason in [InputBlockReason.viewOnly, .passwordField, .screenLocked] {
                phone.store.handleIncomingInputBlock(reason)
                #expect(!phone.store.isPhoneKeyboardOpen, "\(reason)")
                phone.input.insertText("secret")
                #expect(await phone.events().isEmpty, "\(reason)")
                #expect(phone.store.visibleInputBlock == reason)
            }
        }
    }

    @Test("The Mac keyboard takes the place of the phone keyboard with no held key [control:phone-keyboard-swap-back]")
    func swapBackHoldsNoKey() async throws {
        try await withPhone { phone in
            phone.store.beginHeldOnScreenModifier(.command)
            phone.input.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
            #expect(phone.input.isFirstResponder)

            phone.store.swapKeyboard(to: .mac)
            phone.sync()

            #expect(!phone.input.isFirstResponder)
            #expect(phone.responder.isFirstResponder)
            #expect(phone.store.keyboardForwarder.heldScancodes.isEmpty)
            #expect(phone.store.keyboardForwarder.onScreenModifiers.isEmpty)
            #expect(await phone.typedText() == "ni")
            let command = await phone.events().compactMap { event -> Bool? in
                guard case .key(MacKeycodeMap.command, let isDown, _, _) = event else { return nil }
                return isDown
            }
            #expect(command == [true, false])
        }
    }

    @Test("A new field keeps the open composition and forgets the old text [control:phone-keyboard-new-field]")
    func newFieldKeepsTheComposition() async throws {
        try await withPhone { phone in
            phone.input.insertText("a")
            phone.store.handleIncomingTextFocus(TextFocus(field: 2, isOneLine: false, cursor: nil))
            #expect(phone.input.text == PhoneKeyboardText.neutralStart)

            phone.input.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
            phone.store.handleIncomingTextFocus(TextFocus(field: 3, isOneLine: false, cursor: nil))
            #expect(phone.input.markedTextRange != nil)
            #expect(await phone.typedText() == "a")
        }
    }

    @Test("Only the hide key of an iPad closes the keyboard, not a swap or a page [control:phone-keyboard-hide-key]")
    func hideKeyClosesTheKeyboard() async throws {
        try await withPhone { phone in
            phone.input.hasHideKey = true
            phone.store.swapKeyboard(to: .mac)
            phone.sync()
            #expect(phone.store.screenSetup.isKeyboardShown)
            phone.store.swapKeyboard(to: .phone)
            phone.sync()
            #expect(phone.input.isFirstResponder)

            phone.responder.syncFirstResponder(shouldCaptureFocus: false, usesPhoneKeyboard: true)
            #expect(!phone.input.isFirstResponder)
            #expect(phone.store.screenSetup.isKeyboardShown)
            phone.sync()
            #expect(phone.input.isFirstResponder)

            _ = phone.input.resignFirstResponder()
            #expect(!phone.store.screenSetup.isKeyboardShown)
        }
    }

    @Test("VoiceOver finds the text only while the phone keyboard is open [control:phone-keyboard-voiceover]")
    func voiceOverFindsTheTextOnlyWhenOpen() async throws {
        try await withPhone { phone in
            #expect(phone.input.isAccessibilityElement)
            #expect(phone.input.accessibilityValue?.isEmpty == true)
            #expect(phone.input.accessibilityFrame.size == CGSize(width: 300, height: 44))
            phone.input.insertText("hello")
            #expect(phone.input.accessibilityValue == "hello")

            phone.store.swapKeyboard(to: .mac)
            phone.sync()
            #expect(!phone.input.isAccessibilityElement)
            #expect(phone.input.accessibilityElementsHidden)
        }
    }

    @Test(
        "The keyboard focus changes after a screen update [control:keyboard-focus-after-update]"
    )
    func focusChangesAfterTheUpdate() async throws {
        try await withPhone { phone in
            phone.responder.syncFirstResponder(shouldCaptureFocus: true)
            phone.responder.syncFirstResponderAfterUpdate(shouldCaptureFocus: true, mode: .hardwareOnly)
            phone.responder.syncFirstResponderAfterUpdate(shouldCaptureFocus: true, mode: .phoneText)
            #expect(phone.responder.isFirstResponder)
            try await waitForClientCondition(label: "the focus") { phone.input.isFirstResponder }
            #expect(!phone.responder.isFirstResponder)
        }
    }

    @Test("Correction is off in one-line fields and for code [control:phone-keyboard-correction]")
    func correctionIsOffForCodeAndOneLine() async throws {
        try await withPhone { phone in
            #expect(phone.input.autocorrectionType == .default)
            phone.store.handleIncomingTextFocus(TextFocus(field: 2, isOneLine: true, cursor: nil))
            phone.sync()
            #expect(phone.input.autocorrectionType == .no)
            #expect(phone.input.autocapitalizationType == .none)

            phone.store.handleIncomingTextFocus(TextFocus(field: 3, isOneLine: false, cursor: nil))
            try phone.store.handleIncomingFrontmostApp(FrontmostAppBundleID("com.apple.Terminal"))
            phone.sync()
            #expect(phone.input.autocorrectionType == .no)
        }
    }
}
