import SwiftUI

private let palette = KitPalette.standard

struct WorkspaceGuideCard: View {
    private static let praiseTime = Duration.milliseconds(600)

    let store: WorkspaceStore
    let card: GuideCard

    @State private var praised: GuideCard?

    var body: some View {
        GuideCardView(
            card: praised ?? card,
            model: store.screenSetup.model,
            needsKeyboard: store.needsKeyboardForPractice,
            rules: store.pictureTouchRules,
            isDone: praised != nil,
            onClose: store.closeGuideCard
        )
        .transition(.opacity)
        .onChange(of: card, initial: true) { previous, _ in
            if case let .practice(.step(step, _, _)) = previous,
               store.touchAndToolbar.practice?.done.contains(step) == true {
                praised = previous
            }
            if store.guideCardDidShow(card) {
                announce()
            }
        }
        .task(id: praised) {
            if praised != nil, await (try? Task.sleep(for: Self.praiseTime)) != nil {
                praised = nil
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: praised) { $1 != nil }
    }

    private func announce() {
        let sentence = card.spokenSentence(
            for: store.screenSetup.model,
            needsKeyboard: store.needsKeyboardForPractice,
            rules: store.pictureTouchRules
        )
        AccessibilityNotification.Announcement(String(localized: sentence)).post()
    }
}

struct GuideCardObserverModifier: ViewModifier {
    let store: WorkspaceStore

    func body(content: Content) -> some View {
        content.onChange(of: store.visibleGuideCard) { previous, card in
            if card == nil, let previous, store.guide.shownCard == previous {
                store.guideCardDidHide(previous)
            }
        }
    }
}

struct PracticeEndPulse: ViewModifier {
    let isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.phaseAnimator([1, 1.14, 1], trigger: isOn) { view, scale in
            view.scaleEffect(isOn && !reduceMotion ? scale : 1)
        } animation: { _ in
            KitMotion.follow.animation(reduceMotion: reduceMotion)
        }
    }
}

struct GuideCardView: View {
    let card: GuideCard
    let model: ScreenModel
    let needsKeyboard: Bool
    let rules: PictureTouchRules
    var isDone = false
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        if isDone {
                            glyphTile
                        } else {
                            progressLabel
                        }
                        Spacer(minLength: 0)
                        closeButton
                    }
                    .lineLimit(1)
                    sentenceLabel
                }
            } else {
                HStack(spacing: 12) {
                    glyphTile
                    VStack(alignment: .leading, spacing: 2) {
                        progressLabel
                        sentenceLabel
                    }
                    Spacer(minLength: 0)
                    closeButton
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background {
            Color.clear
                .glassEffect(
                    .regular.tint(palette.barButton.color),
                    in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
                )
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.guideCard")
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var glyphTile: some View {
        KitGlyphTile(systemImage: isDone ? "checkmark" : card.systemImage, tint: isDone ? .green : .blue, size: 32)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var progressLabel: some View {
        if let place = card.place {
            Text(verbatim: place.short)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .minimumScaleFactor(0.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var sentenceLabel: some View {
        Text(card.shownSentence(for: model, needsKeyboard: needsKeyboard, rules: rules))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.textPrimary.color)
            .minimumScaleFactor(0.5)
            .allowsHitTesting(false)
            .accessibilityLabel(Text(card.spokenSentence(for: model, needsKeyboard: needsKeyboard, rules: rules)))
            .accessibilityValue(card.progress.map { Text($0) } ?? Text(verbatim: ""))
            .accessibilityIdentifier("workspace.guideCard.text")
    }

    private var closeButton: some View {
        KitTap(action: onClose) {
            Text(card.closesByItself ? "Close" : "Skip")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .minimumScaleFactor(0.5)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(card.closesByItself ? Text("Close") : Text("Skip Practice"))
        .accessibilityIdentifier("workspace.guideCard.close")
    }
}

extension GuideCard {
    func spokenSentence(
        for model: ScreenModel,
        needsKeyboard: Bool,
        rules: PictureTouchRules
    ) -> LocalizedStringResource {
        switch self {
        case .practice(.finished): "You are ready. Open Vetro Controls for everything else."
        case .practice(.step(.type, _, _)) where needsKeyboard: "Open Vetro Controls, then Keyboard. Type a letter."
        case .practice, .hint: shownSentence(for: model, needsKeyboard: needsKeyboard, rules: rules)
        }
    }

    func shownSentence(
        for model: ScreenModel,
        needsKeyboard: Bool,
        rules: PictureTouchRules
    ) -> LocalizedStringResource {
        switch self {
        case let .hint(topic): topic.sentence
        case .practice(.finished): "You are ready. Everything else is behind the V."
        case let .practice(.step(step, _, _)): step.sentence(for: model, needsKeyboard: needsKeyboard, rules: rules)
        }
    }
}

extension PracticeStep {
    func sentence(
        for model: ScreenModel,
        needsKeyboard: Bool,
        rules: PictureTouchRules
    ) -> LocalizedStringResource {
        switch (self, model) {
        case (.move, _): "Slide one finger to move the pointer on your Mac."
        case (.click, .pointer): "Tap with one finger to click."
        case (.click, .touch): "Tap the Mac picture to click there."
        case (.bigger, _): "Pinch the Mac picture to make it bigger."
        case (.scroll, .touch) where rules == .content: "Slide one finger up or down on the Mac picture to scroll."
        case (.scroll, _): "Slide two fingers up or down to scroll."
        case (.type, _) where needsKeyboard: "Pull the V button up. Type a letter."
        case (.type, _): "Type a letter. It goes to your Mac."
        }
    }

    fileprivate var systemImage: String {
        switch self {
        case .move: "cursorarrow.motionlines"
        case .click: "cursorarrow.click"
        case .bigger: "arrow.up.left.and.arrow.down.right"
        case .scroll: "arrow.up.and.down"
        case .type: "keyboard"
        }
    }
}

private extension GuideCard {
    var place: KitStepPlace? {
        guard case let .practice(.step(_, number, count)) = self else {
            return nil
        }
        return KitStepPlace(number: number, count: count)
    }

    var progress: LocalizedStringResource? {
        place.map { "\($0.number) of \($0.count)" }
    }

    var systemImage: String {
        switch self {
        case let .hint(topic): topic.systemImage
        case .practice(.finished): "checkmark"
        case let .practice(.step(step, _, _)): step.systemImage
        }
    }
}

struct ToolHintCard: View {
    let store: WorkspaceStore
    let tool: ScreenTool

    var body: some View {
        if let hint = store.sheetHint(for: tool) {
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: tool.systemImage, tint: .blue), title: hint)
            }
            .accessibilityIdentifier("workspace.toolHint")
            .onAppear { store.hintDidShow(.tool(tool)) }
            .onDisappear { store.endHint(.tool(tool)) }
        }
    }
}
