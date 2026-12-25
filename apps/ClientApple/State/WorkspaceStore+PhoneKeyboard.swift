import CoreProtocol
import Foundation

@MainActor
protocol PhoneTextInput: AnyObject {
    var isFirstResponder: Bool { get }
    func finish()
    func forgetSentText()
}

struct PhoneTypingRuntime {
    weak var input: (any PhoneTextInput)?
    var isTyping = false
}

extension WorkspaceStore {
    var canKeepTypedLines: Bool {
        sessionStateMachine.negotiatedFeatures?.contains(.textEntry) == true
    }

    var canSwapKeyboard: Bool {
        screenSetup.isKeyboardShown
            && canKeepTypedLines
            && !screenState.hasHardwareKeyboard
            && inputBlockReason == nil
            && isEffectiveInputEnabled
    }

    var isPhoneKeyboardOpen: Bool {
        canSwapKeyboard && screenSetup.keyboard == .phone
    }

    var shownKeyboard: KeyboardKind? {
        guard screenSetup.isKeyboardShown else {
            return nil
        }
        if screenSetup.keyboard == .phone, screenState.hasHardwareKeyboard {
            return nil
        }
        return isPhoneKeyboardOpen ? .phone : .mac
    }

    var shownScreenSetup: ScreenSetup {
        var setup = screenSetup
        setup.isKeyboardShown = shownKeyboard != nil
        return setup
    }

    var allowsTextCorrection: Bool {
        guard textFocus?.isOneLine != true else {
            return false
        }
        return switch activeShortcutPreset {
        case .terminal, .xcode, .codeEditor: false
        case .universal, .browser, .finder: true
        }
    }

    func phoneKeyboardCovers(_ height: CGFloat, isLandscape: Bool) {
        if screenState.phoneKeyboardHeights[isLandscape] != height {
            screenState.phoneKeyboardHeights[isLandscape] = height
        }
    }

    func phoneKeyboardHidden(isFloating: Bool, isLandscape: Bool) {
        guard phoneTyping.input?.isFirstResponder == true else {
            return
        }
        if isFloating {
            phoneKeyboardCovers(0, isLandscape: isLandscape)
        } else {
            phoneKeyboardClosed()
        }
    }

    func phoneKeyboardClosed() {
        if isPhoneKeyboardOpen, isWorkspaceFocused {
            selectScreenTool(.keyboard)
        }
    }

    func showComposition(_ text: String) {
        if screenState.composition != text {
            screenState.composition = text
        }
    }

    func finishPhoneText() {
        if !phoneTyping.isTyping {
            phoneTyping.input?.finish()
        }
    }

    func typeOnPhone(_ effects: [PhoneKeyboardEffect], isReplacement: Bool = false) -> Bool {
        guard isPhoneKeyboardOpen, canUseOnScreenKeys else {
            showInputBlockNotice()
            return false
        }
        phoneTyping.isTyping = true
        defer { phoneTyping.isTyping = false }
        for effect in replacingCompletion(effects, isReplacement: isReplacement) {
            switch effect {
            case let .delete(count):
                for _ in 0 ..< (keyboardForwarder.effectiveOnScreenModifiers.isEmpty ? count : 1) {
                    press(.type(MacKeyboardView.deleteBackward))
                }
            case let .type(text):
                sendTypedText(text)
            case .pressReturn:
                press(.type(MacKeyboardView.returnKey))
            }
        }
        return true
    }

    private func replacingCompletion(
        _ effects: [PhoneKeyboardEffect],
        isReplacement: Bool
    ) -> [PhoneKeyboardEffect] {
        guard textFocus?.isOneLine == true, case let .delete(count) = effects.first,
              effects.count > 1 || count > 1 || isReplacement,
              keyboardForwarder.effectiveOnScreenModifiers.isEmpty
        else {
            return effects
        }
        let thinSpace = "\u{202F}"
        return [.type(thinSpace), .delete(count: count + 1)] + effects.dropFirst()
    }

    func pressShortcut(typing text: String) -> Bool {
        guard !keyboardForwarder.effectiveOnScreenModifiers.subtracting(.shift).isEmpty else {
            return false
        }
        guard text.count == 1, let character = text.first else {
            keyboardForwarder.clearTappedModifiers()
            return false
        }
        guard let cap = MacKeyboardView.cap(typing: character) else {
            keyboardForwarder.clearTappedModifiers()
            return true
        }
        press(.type(cap))
        return true
    }

    private func sendTypedText(_ text: String) {
        let isShifted = shownKeyModifiers == .shift
        let events = TypedText.pieces(
            of: TypedText.clean(isShifted ? text.uppercased() : text),
            limit: InputEvent.maxDictatedBytes
        ) { $0.utf8.count }.map(InputEvent.typedText)
        keyboardForwarder.clearTappedModifiers()
        noteTyping()
        enqueueInputEvents(events)
    }
}
