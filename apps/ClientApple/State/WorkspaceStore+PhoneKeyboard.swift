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
        screenSetup.isKeyboardShown && keyboardAlternative != nil
    }

    var keyboardAlternative: KeyboardKind? {
        guard !screenSetup.hasGamepad, canUsePhoneKeyboard else { return nil }
        return screenSetup.keyboard == .phone ? .mac : .phone
    }

    var keyboardToShow: KeyboardKind {
        screenSetup.keyboard == .phone && canUsePhoneKeyboard ? .phone : .mac
    }

    private var canUsePhoneKeyboard: Bool {
        canKeepTypedLines
            && !screenState.hasHardwareKeyboard
            && inputBlockReason == nil
            && isEffectiveInputEnabled
    }

    var isPhoneKeyboardOpen: Bool {
        canSwapKeyboard && screenSetup.keyboard == .phone
    }

    var shownKeyboard: KeyboardKind? {
        guard screenSetup.isKeyboardShown, !screenSetup.hasGamepad else {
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
        guard isPhoneKeyboardOpen, canUseOnScreenKeys, !isToolFanOpen else {
            showInputBlockNotice()
            return false
        }
        phoneTyping.isTyping = true
        defer { phoneTyping.isTyping = false }
        var rest = replacingCompletion(effects, isReplacement: isReplacement)[...]
        while let effect = rest.popFirst() {
            switch effect {
            case let .delete(count):
                if keyboardForwarder.effectiveOnScreenModifiers.isEmpty, case let .type(text) = rest.first {
                    rest.removeFirst()
                    sendTypedText(text, deleting: count)
                } else {
                    sendDeletes(count)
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
        guard let textFocus, textFocus.isOneLine, case let .delete(count) = effects.first,
              effects.count > 1 || (textFocus.hasSelection && (count > 1 || isReplacement)),
              keyboardForwarder.effectiveOnScreenModifiers.isEmpty
        else {
            return effects
        }
        let thinSpace = "\u{202F}"
        return [.type(thinSpace), .delete(count: count + 1)] + effects.dropFirst()
    }

    func pressShortcut(typing text: String) -> Bool {
        guard !isToolFanOpen, !keyboardForwarder.effectiveOnScreenModifiers.subtracting(.shift).isEmpty else {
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

    private func sendDeletes(_ count: Int) {
        if count > 1, keyboardForwarder.effectiveOnScreenModifiers.isEmpty {
            sendTypedText("", deleting: count)
        } else {
            press(.type(MacKeyboardView.deleteBackward))
        }
    }

    private func sendTypedText(_ text: String, deleting count: Int = 0) {
        let isShifted = shownKeyModifiers == .shift
        let pieces = TypedText.pieces(
            of: TypedText.clean(isShifted ? text.uppercased() : text),
            limit: InputEvent.maxDictatedBytes
        ) { $0.utf8.count }
        keyboardForwarder.clearTappedModifiers()
        noteTyping()
        enqueueInputEvents(Self.events(typing: pieces, deleting: count))
    }

    private static func events(typing pieces: [String], deleting count: Int) -> [InputEvent] {
        let limit = Int(InputEvent.maxTypedDeletes)
        var events: [InputEvent] = []
        var remaining = count
        while remaining > limit {
            events.append(.typedText("", deleting: InputEvent.maxTypedDeletes))
            remaining -= limit
        }
        if remaining > 0 || !pieces.isEmpty {
            events.append(.typedText(pieces.first ?? "", deleting: UInt16(remaining)))
        }
        return events + pieces.dropFirst().map { .typedText($0) }
    }
}
