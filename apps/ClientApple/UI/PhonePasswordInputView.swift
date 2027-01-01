import CoreProtocol
import SwiftUI
import UIKit

@MainActor
final class PhonePasswordInputView: UITextField, UITextFieldDelegate, PhonePasswordTextInput {
    private var store: WorkspaceStore
    private var isClearing = false
    private(set) var isLeaving = false
    var hasHideKey = UIDevice.current.userInterfaceIdiom == .pad

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: CGRect(x: 0, y: 0, width: 200, height: 36))
        delegate = self
        borderStyle = .none
        backgroundColor = .clear
        textColor = .label
        tintColor = .tintColor
        font = .preferredFont(forTextStyle: .callout)
        adjustsFontForContentSizeCategory = true
        maximumContentSizeCategory = .extraExtraExtraLarge
        returnKeyType = .default
        clearButtonMode = .never
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        writingToolsBehavior = .none
        enablesReturnKeyAutomatically = false
        accessibilityIdentifier = "workspace.passwordField"
        accessibilityLabel = String(localized: "Password for the Mac")
        accessibilityHint = String(localized: "Type or choose a saved password to send it to the Mac.")
        applyContentKind(store.activePasswordInputKind)
        addTarget(self, action: #selector(editingDidChange), for: .editingChanged)
        store.phoneTyping.passwordInput = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for PhonePasswordInputView")
    }

    var hasWindow: Bool {
        window != nil
    }

    override var accessibilityValue: String? {
        get { nil }
        set {}
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            store.phoneTyping.passwordInput = self
            store.phoneTyping.onPasswordResponderMounted?()
        } else if store.phoneTyping.passwordInput === self {
            clearAndForget()
            store.phoneTyping.passwordInput = nil
        }
    }

    func sync(store: WorkspaceStore, kind: PasswordInputContentKind) {
        self.store = store
        store.phoneTyping.passwordInput = self
        applyContentKind(kind)
    }

    private func applyContentKind(_ kind: PasswordInputContentKind) {
        let wantsSecure = kind == .password
        let wantedContentType: UITextContentType = switch kind {
        case .password: .password
        case .username: .username
        case .oneTimeCode: .oneTimeCode
        }
        let wantedKeyboard: UIKeyboardType = kind == .oneTimeCode ? .asciiCapableNumberPad : .default
        let placeholderText = String(localized: kind.placeholder)
        if placeholder != placeholderText {
            placeholder = placeholderText
        }
        let needsReload = isSecureTextEntry != wantsSecure
            || textContentType != wantedContentType
            || keyboardType != wantedKeyboard
        guard needsReload else {
            return
        }
        clearAndForget()
        isSecureTextEntry = wantsSecure
        textContentType = wantedContentType
        keyboardType = wantedKeyboard
        if isFirstResponder {
            reloadInputViews()
        }
    }

    func clearAndForget() {
        isClearing = true
        text = ""
        undoManager?.removeAllActions()
        isClearing = false
    }

    func leave(_ change: () -> Bool) {
        isLeaving = true
        _ = change()
        isLeaving = false
    }

    func focusAsFirstResponder() -> Bool {
        becomeFirstResponder()
    }

    func resignAsFirstResponder() -> Bool {
        resignFirstResponder()
    }

    override func canPerformAction(_ action: Selector, withSender _: Any?) -> Bool {
        action == #selector(UIResponderStandardEditActions.paste(_:))
    }

    override func paste(_: Any?) {
        guard let raw = UIPasteboard.general.string else {
            return
        }
        let sanitized = Self.sanitizePastedPassword(raw)
        clearAndForget()
        guard !sanitized.isEmpty else {
            return
        }
        _ = store.typePasswordOnPhone([.type(sanitized)])
    }

    static func sanitizePastedPassword(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
    }

    override func deleteBackward() {
        let current = text ?? ""
        if current.isEmpty {
            _ = store.typePasswordOnPhone([.delete(count: 1)])
        } else {
            super.deleteBackward()
        }
    }

    func textFieldShouldReturn(_: UITextField) -> Bool {
        clearAndForget()
        _ = store.typePasswordOnPhone([.pressReturn])
        return false
    }

    func textField(
        _: UITextField,
        shouldChangeCharactersIn _: NSRange,
        replacementString string: String
    ) -> Bool {
        guard !isClearing, !string.isEmpty else {
            return true
        }
        return !store.pressShortcut(typing: string)
    }

    @objc
    private func editingDidChange() {
        guard !isClearing else {
            return
        }
        let entered = text ?? ""
        clearAndForget()
        guard !entered.isEmpty else {
            return
        }
        _ = store.typePasswordOnPhone([.type(entered)])
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !store.forwardPresses(presses, isDown: true) {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !store.forwardPresses(presses, isDown: false) {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        store.cancelPresses(presses)
        super.pressesCancelled(presses, with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            store.updateWorkspaceFocus(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        clearAndForget()
        let usedHideKey = hasHideKey && isFirstResponder && !isLeaving && window != nil
        let resigned = super.resignFirstResponder()
        if resigned, usedHideKey {
            store.phoneKeyboardClosed()
        }
        if resigned {
            store.keyboardViewResigned(isSwap: isLeaving || usedHideKey)
        }
        return resigned
    }
}

struct PhonePasswordFieldRepresentable: UIViewRepresentable {
    let store: WorkspaceStore
    let kind: PasswordInputContentKind

    func makeUIView(context _: Context) -> PhonePasswordInputView {
        PhonePasswordInputView(store: store)
    }

    func updateUIView(_ uiView: PhonePasswordInputView, context _: Context) {
        uiView.sync(store: store, kind: kind)
    }
}
