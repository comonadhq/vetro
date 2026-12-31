import CoreProtocol
import Foundation

enum KeyboardResponderMode: Equatable, Sendable {
    case hardwareOnly
    case phoneText
    case phonePassword
}

enum PasswordInputContentKind: String, CaseIterable, Equatable, Sendable {
    case password
    case username
    case oneTimeCode

    var title: LocalizedStringResource {
        switch self {
        case .password: "Password"
        case .username: "Username"
        case .oneTimeCode: "Code"
        }
    }

    var placeholder: LocalizedStringResource {
        switch self {
        case .password: "Type or AutoFill password"
        case .username: "Type or AutoFill username"
        case .oneTimeCode: "Type or AutoFill code"
        }
    }
}

@MainActor
protocol PhoneTextInput: AnyObject {
    var isFirstResponder: Bool { get }
    func finish()
    func forgetSentText()
}

@MainActor
protocol PhonePasswordTextInput: AnyObject {
    var isFirstResponder: Bool { get }
    var isLeaving: Bool { get }
    var hasWindow: Bool { get }
    func clearAndForget()
    func leave(_ change: () -> Bool)
    func focusAsFirstResponder() -> Bool
    func resignAsFirstResponder() -> Bool
}

enum PhoneTypingKind: Equatable, Sendable {
    case idle
    case text
    case password
}

struct PhoneTypingRuntime {
    weak var input: (any PhoneTextInput)?
    weak var passwordInput: (any PhonePasswordTextInput)?
    var onPasswordResponderMounted: (() -> Void)?
    var typingKind: PhoneTypingKind = .idle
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

    var canOpenManualPasswordInput: Bool {
        connectionState.isConnected
            && canKeepTypedLines
            && inputBlockReason == nil
            && isEffectiveInputEnabled
            && !faceIDLockController.shouldBlockVideoFrames
            && !screenSetup.hasGamepad
            && !blocksManualInputOnMac
    }

    var isAutoPasswordInputWanted: Bool {
        canOpenManualPasswordInput && textFocus?.isPassword == true
    }

    var isPasswordInputActive: Bool {
        canOpenManualPasswordInput && (isAutoPasswordInputWanted || screenState.isManualPasswordInputOpen)
    }

    var activePasswordInputKind: PasswordInputContentKind {
        textFocus?.isPassword == true ? .password : screenState.passwordInputContentKind
    }

    var isPhoneKeyboardOpen: Bool {
        canSwapKeyboard && screenSetup.keyboard == .phone
    }

    var keyboardResponderMode: KeyboardResponderMode {
        if isPasswordInputActive, !passwordFillState.isInProgress, !macUnlockState.isInProgress {
            return .phonePassword
        }
        return isPhoneKeyboardOpen ? .phoneText : .hardwareOnly
    }

    var shownKeyboard: KeyboardKind? {
        guard !screenSetup.hasGamepad else {
            return nil
        }
        if isPasswordInputActive, !screenState.hasHardwareKeyboard {
            return .phone
        }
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

    func openManualPasswordInput(kind: PasswordInputContentKind = .password) {
        guard canOpenManualPasswordInput else {
            showInputBlockNotice()
            return
        }
        finishPhoneText()
        screenState.passwordInputContentKind = textFocus?.isPassword == true ? .password : kind
        screenState.isManualPasswordInputOpen = true
        if !screenState.hasHardwareKeyboard, !screenSetup.isKeyboardShown {
            var next = screenSetup
            next.isKeyboardShown = true
            next.keyboard = .phone
            applyScreenSetup(next)
        }
    }

    func setManualPasswordInputKind(_ kind: PasswordInputContentKind) {
        guard textFocus?.isPassword != true else {
            screenState.passwordInputContentKind = .password
            return
        }
        screenState.passwordInputContentKind = kind
    }

    func closeManualPasswordInput() {
        phoneTyping.passwordInput?.clearAndForget()
        screenState.isManualPasswordInputOpen = false
        screenState.passwordInputContentKind = .password
    }

    func toggleManualPasswordInput() {
        if screenState.isManualPasswordInputOpen {
            closeManualPasswordInput()
        } else {
            openManualPasswordInput()
        }
    }

    func phoneKeyboardCovers(_ height: CGFloat, isLandscape: Bool) {
        if screenState.phoneKeyboardHeights[isLandscape] != height {
            screenState.phoneKeyboardHeights[isLandscape] = height
        }
    }

    func phoneKeyboardHidden(isFloating: Bool, isLandscape: Bool) {
        let isPhoneFocused = phoneTyping.input?.isFirstResponder == true
            || phoneTyping.passwordInput?.isFirstResponder == true
        guard isPhoneFocused else {
            return
        }
        if isFloating {
            phoneKeyboardCovers(0, isLandscape: isLandscape)
        } else {
            phoneKeyboardClosed()
        }
    }

    func phoneKeyboardClosed() {
        if screenState.isManualPasswordInputOpen {
            closeManualPasswordInput()
        }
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
        if phoneTyping.typingKind == .idle {
            phoneTyping.input?.finish()
        }
    }

    func typePasswordOnPhone(_ effects: [PhoneKeyboardEffect]) -> Bool {
        guard isPasswordInputActive, isEffectiveInputEnabled, inputBlockReason == nil, !isToolFanOpen else {
            showInputBlockNotice()
            return false
        }
        if !isResponderFocused, phoneTyping.passwordInput?.isFirstResponder == true {
            isResponderFocused = true
        }
        phoneTyping.typingKind = .password
        defer { phoneTyping.typingKind = .idle }
        var sentSecret = false
        var sentAny = false
        for effect in effects {
            switch effect {
            case let .delete(count):
                if sendPasswordDeletes(count) {
                    sentAny = true
                }
            case let .type(text):
                guard !text.isEmpty else { continue }
                if sendRawPasswordText(text) {
                    sentSecret = true
                    sentAny = true
                }
            case .pressReturn:
                noteTyping()
                if tapOnScreenKey(scancode: MacKeyboardView.returnKey.scancode) != nil {
                    sentAny = true
                }
            }
        }
        if sentSecret {
            screenState.passwordSentCount &+= 1
        }
        return sentAny
    }

    func typeOnPhone(_ effects: [PhoneKeyboardEffect], isReplacement: Bool = false) -> Bool {
        guard isPhoneKeyboardOpen, canUseOnScreenKeys, !isToolFanOpen else {
            showInputBlockNotice()
            return false
        }
        phoneTyping.typingKind = .text
        defer { phoneTyping.typingKind = .idle }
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

    var allowsTransientAutoFillDelivery: Bool {
        !isWorkspaceFocused
            && faceIDLockController.sceneState == .inactive
            && !faceIDLockController.shouldBlockVideoFrames
            && !isModalPresented
            && !displayFocusState.isDisplayFocusSheetPresented
            && tailnetSignInSheet == nil
            && !isAnswerPanelOpen
            && (isResponderFocused || phoneTyping.passwordInput?.isFirstResponder == true)
    }

    private func sendPasswordDeletes(_ count: Int) -> Bool {
        let allowAutoFill = allowsTransientAutoFillDelivery
        if count > 1 {
            let events = Self.events(typing: [], deleting: count)
            keyboardForwarder.clearTappedModifiers()
            noteTyping()
            return enqueueInputEvents(events, allowTransientAutoFill: allowAutoFill) != nil
        }
        noteTyping()
        if allowAutoFill {
            let code = MacKeyboardView.deleteBackward.scancode
            let tap: [InputEvent] = [
                .key(scancode: code, isDown: true, modifiers: []),
                .key(scancode: code, isDown: false, modifiers: [])
            ]
            return enqueueInputEvents(tap, allowTransientAutoFill: true) != nil
        }
        return tapOnScreenKey(scancode: MacKeyboardView.deleteBackward.scancode) != nil
    }

    private func sendRawPasswordText(_ text: String) -> Bool {
        let pieces = TypedText.pieces(of: text, limit: InputEvent.maxDictatedBytes) { $0.utf8.count }
        guard !pieces.isEmpty else {
            return false
        }
        keyboardForwarder.clearTappedModifiers()
        noteTyping()
        return enqueueInputEvents(
            Self.events(typing: pieces, deleting: 0),
            allowTransientAutoFill: allowsTransientAutoFillDelivery
        ) != nil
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
