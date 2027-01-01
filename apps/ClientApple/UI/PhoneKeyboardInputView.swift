import CoreProtocol
import UIKit

final class PhoneKeyboardInputView: UITextView, UITextViewDelegate, PhoneTextInput {
    private var store: WorkspaceStore
    private var typed = PhoneKeyboardText()
    var hasHideKey = UIDevice.current.userInterfaceIdiom == .pad
    var syllablePause = Duration.milliseconds(600)
    private var isChangingText = false
    private(set) var isLeaving = false
    private var place = CGRect.zero
    private var slideStart = CGPoint.zero
    private var slideSteps = (x: 0, y: 0)
    private var syllableTimer: Task<Void, Never>?

    private static let room: CGFloat = 1000
    private static let pointsPerColumn: CGFloat = 9
    private static let pointsPerRow: CGFloat = 22

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: CGRect(x: 0, y: 0, width: 2 * Self.room, height: 2 * Self.room), textContainer: nil)
        textContainerInset = UIEdgeInsets(top: Self.room, left: Self.room, bottom: 0, right: 0)
        delegate = self
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        textColor = .clear
        tintColor = .clear
        isScrollEnabled = false
        accessibilityLabel = String(localized: "Text for the Mac")
        accessibilityHint = String(localized: "Your text goes to the Mac while you type.")
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        spellCheckingType = .no
        grammarCheckingType = .no
        mathExpressionCompletionType = .no
        writingToolsBehavior = .none
        supportsAdaptiveImageGlyph = false
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        startAgain()
        store.phoneTyping.input = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for PhoneKeyboardInputView")
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        .none
    }

    override var textInputContextIdentifier: String? {
        store.activeConnectedHostPublicKeyHex
    }

    override func hitTest(_: CGPoint, with _: UIEvent?) -> UIView? {
        nil
    }

    override func canPerformAction(_ action: Selector, withSender _: Any?) -> Bool {
        action == #selector(UIResponderStandardEditActions.paste(_:))
    }

    override var accessibilityValue: String? {
        get { String(text.dropFirst(PhoneKeyboardText.neutralStart.count)) }
        set {}
    }

    override var accessibilityFrame: CGRect {
        get {
            let line = CGRect(origin: CGPoint(x: Self.room, y: Self.room), size: place.size)
            return UIAccessibility.convertToScreenCoordinates(line, in: self)
        }
        set {}
    }

    func sync(store: WorkspaceStore, place: CGRect, isReachable: Bool) {
        self.store = store
        self.place = place
        frame.origin = CGPoint(x: place.minX - Self.room, y: place.minY - Self.room)
        isAccessibilityElement = isReachable && store.isPhoneKeyboardOpen
        accessibilityElementsHidden = !isAccessibilityElement
        let correction: UITextAutocorrectionType = store.allowsTextCorrection ? .default : .no
        let capitals: UITextAutocapitalizationType = store.allowsTextCorrection ? .sentences : .none
        let letters: UIKeyboardType = store.shownKeyModifiers.subtracting(.shift).isEmpty ? .default : .asciiCapable
        guard autocorrectionType != correction || autocapitalizationType != capitals || keyboardType != letters else {
            return
        }
        autocorrectionType = correction
        autocapitalizationType = capitals
        keyboardType = letters
        if isFirstResponder {
            reloadInputViews()
        }
    }

    override func paste(_: Any?) {
        guard let pasted = UIPasteboard.general.string else {
            return
        }
        finish()
        _ = store.typeOnPhone([.type(pasted)])
    }

    func finish() {
        guard !isChangingText, !typed.isAtStart || markedTextRange != nil else {
            return
        }
        isChangingText = true
        unmarkText()
        isChangingText = false
        settle(isFinished: true)
        startAgain()
    }

    func forgetSentText() {
        if markedTextRange == nil, typed.waitingSyllable.isEmpty {
            startAgain()
        }
    }

    func textView(_: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !text.isEmpty else {
            return true
        }
        if text == ". ", !store.allowsTextCorrection {
            insertText(range.length == 0 ? "  " : " ")
            return false
        }
        return !store.pressShortcut(typing: text)
    }

    func textViewDidChange(_: UITextView) {
        guard !isChangingText else {
            return
        }
        settle(isFinished: false)
        guard markedTextRange == nil, typed.waitingSyllable.isEmpty else {
            return
        }
        if text.count < PhoneKeyboardText.neutralStart.count || text.last == "\n" {
            startAgain()
        }
    }

    func textViewDidChangeSelection(_: UITextView) {
        guard !isChangingText, markedTextRange == nil, selectedRange != endOfText else {
            return
        }
        selectedRange = endOfText
    }

    private var endOfText: NSRange {
        NSRange(location: text.utf16.count, length: 0)
    }

    private var markedText: String {
        markedTextRange.flatMap { text(in: $0) } ?? ""
    }

    private var settledText: String {
        guard let marked = markedTextRange,
              let before = textRange(from: beginningOfDocument, to: marked.start),
              let after = textRange(from: marked.end, to: endOfDocument)
        else {
            return text
        }
        return (text(in: before) ?? "") + (text(in: after) ?? "")
    }

    private func settle(isFinished: Bool) {
        syllableTimer?.cancel()
        let effects = typed.settle(settledText, isFinished: isFinished)
        let isReplacement = !typed.waitingSyllable.isEmpty
        guard effects.isEmpty || store.typeOnPhone(effects, isReplacement: isReplacement) else {
            startAgain()
            return
        }
        store.showComposition(typed.waitingSyllable + markedText)
        guard !typed.waitingSyllable.isEmpty else {
            return
        }
        syllableTimer = Task { [weak self] in
            guard let pause = self?.syllablePause else {
                return
            }
            try? await Task.sleep(for: pause)
            if !Task.isCancelled {
                self?.settle(isFinished: true)
            }
        }
    }

    private func startAgain() {
        syllableTimer?.cancel()
        isChangingText = true
        text = PhoneKeyboardText.neutralStart
        selectedRange = endOfText
        isChangingText = false
        typed.startAgain()
        store.showComposition("")
    }

    override func beginFloatingCursor(at point: CGPoint) {
        finish()
        slideStart = point
        slideSteps = (0, 0)
    }

    override func updateFloatingCursor(at point: CGPoint) {
        let next = (
            x: Int((point.x - slideStart.x) / Self.pointsPerColumn),
            y: Int((point.y - slideStart.y) / Self.pointsPerRow)
        )
        let arrows = MacKeyboardView.arrowKeys
        slide(next.x - slideSteps.x, back: arrows[0], forward: arrows[3])
        slide(next.y - slideSteps.y, back: arrows[2], forward: arrows[1])
        slideSteps = next
    }

    override func endFloatingCursor() {
        slideSteps = (0, 0)
    }

    private func slide(_ steps: Int, back: MacKeyboardView.KeyCap, forward: MacKeyboardView.KeyCap) {
        guard !store.isToolFanOpen else {
            return
        }
        for _ in 0 ..< abs(steps) {
            store.press(.type(steps < 0 ? back : forward))
        }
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

    func leave(_ change: () -> Bool) {
        isLeaving = true
        _ = change()
        isLeaving = false
    }

    override func resignFirstResponder() -> Bool {
        finish()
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
