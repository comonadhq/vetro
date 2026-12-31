import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct AskPanelView: View {
    let store: WorkspaceStore
    let ask: ClientAsk
    let coversPicture: Bool
    let bottomInset: CGFloat
    let trailingInset: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isFieldFocused: Bool
    @AccessibilityFocusState private var isTitleFocused: Bool

    private static let keyboardSpace: CGFloat = 360
    private static let tooLong: LocalizedStringResource = "This text is too long for one step. Send a shorter part."

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !ask.choices.isEmpty {
                        choices
                    } else if let target = ask.textTarget {
                        field(target)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.bottom, isFieldFocused ? Self.keyboardSpace : max(bottomInset, 12))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
        }
        .approvalsAtTheEdge(ask.textTarget == nil ? .bottom : .top, of: store, inset: bottomInset)
        .frame(maxWidth: KitMetrics.sheetWidth, maxHeight: .infinity)
        .padding(.trailing, trailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas.color)
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { stop() }
        .accessibilityIdentifier("ask.panel")
        .kitAnnouncing(store.ask.isTypedTooLong ? Self.tooLong : nil)
        .task {
            try? await Task.sleep(for: ClientApprovals.settlingTime)
            isTitleFocused = !Task.isCancelled
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            KitGlyphTile(systemImage: "sparkle.magnifyingglass", tint: .blue, size: 30)
            Text(verbatim: ask.request)
                .font(.headline)
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            KitBarButton(kind: .close) { stop() }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var choices: some View {
        title(ask.choices.count > 1 ? "Which One?" : "Is It This One?")
        Text(choiceSentence)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        KitCard {
            ForEach(ask.choices.indices, id: \.self) { index in
                let target = ask.choices[index]
                KitRow(
                    glyph: KitRowGlyph(systemImage: "\(index + 1).circle.fill", tint: .blue),
                    verbatimTitle: target.name,
                    verbatimSubtitle: target.line,
                    action: { Task { await store.chooseAskTarget(index) } },
                    trailing: { KitChevron() }
                )
                .accessibilityLabel(Text(verbatim: "\(index + 1), \(target.name), \(target.line)"))
                .accessibilityIdentifier("ask.choice.\(index)")
            }
        }
    }

    @ViewBuilder
    private func field(_ target: AskTarget) -> some View {
        if store.ask.isTypedTooLong {
            Text(Self.tooLong)
                .font(.footnote)
                .foregroundStyle(palette.textDestructive.color)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } else {
            title("Text for “\(target.name)”")
        }
        HStack(alignment: .bottom, spacing: 8) {
            TextField(
                "Your text",
                text: Binding(get: { store.ask.typed }, set: { store.ask.typed = $0 }),
                axis: .vertical
            )
            .lineLimit(1 ... (dynamicTypeSize.isAccessibilitySize ? 3 : 4))
            .focused($isFieldFocused)
            .padding(12)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
            .accessibilityIdentifier("ask.text")
            .onAppear { isFieldFocused = true }
            sendButton
        }
        if !store.ask.isTypedTooLong {
            Text("Vetro types only your words. It never presses Return.")
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var choiceSentence: LocalizedStringResource {
        if ask.choices.count == 1 {
            "Vetro is not sure. Is this the control that you mean?"
        } else if coversPicture {
            "You approve the step after your choice."
        } else {
            "The picture shows a number at each one. You approve the step after your choice."
        }
    }

    private var sendButton: some View {
        let isReady = !store.ask.typed.isEmpty && !store.ask.isTypedTooLong
        return Button {
            Task { await store.sendAskTyped() }
        } label: {
            Image(systemName: "arrow.up")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(KitTint.blue.color.opacity(isReady ? 1 : 0.4), in: .circle)
        }
        .buttonStyle(.plain)
        .disabled(!isReady)
        .accessibilityLabel(Text("Show the Step"))
        .accessibilityIdentifier("ask.next")
    }

    private func title(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .font(.title2.weight(.semibold))
            .foregroundStyle(palette.textPrimary.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isTitleFocused)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func stop() {
        Task { await store.stopAsk() }
    }
}
