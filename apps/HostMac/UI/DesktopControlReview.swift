import AskEngine
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopControlReview: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let control: ScreenControl
    let action: AskAction
    @Binding var work: Task<Void, Never>?
    @Binding var hovering: Bool

    var body: some View {
        DesktopReviewCard(
            mac: mac,
            desktop: desktop,
            step: .init(
                symbol: control.symbol,
                title: desktop.stepTitle(action, on: control),
                detail: control.isInWebPage ? "Part of a web page" : ""
            ),
            work: $work,
            hovering: $hovering,
            action: desktop.approve
        ) {
            if let label = desktop.request?.label {
                Label { Text(verbatim: label.value.text) } icon: { Image(systemName: "rectangle.split.3x1") }
            }
            if case let .type(text) = action {
                DesktopExactText(desktop: desktop, text: text)
                Text("Vetro adds exactly this text and does not press Return.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            if let retry = desktop.retrying {
                Text("If the list changes, look again for “\(retry)”.").foregroundStyle(palette.textSecondary.color)
            }
        }
    }
}

struct DesktopExactText: View {
    let desktop: DesktopAsk
    let text: String
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(
                "Text to add",
                text: Binding(get: { desktop.reviewedText }, set: { desktop.retype($0) }),
                axis: .vertical
            )
            .textFieldStyle(.plain).font(.title3).lineLimit(1 ... 6)
            .padding(12)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.inner))
            .overlay(RoundedRectangle(cornerRadius: KitRadius.inner).strokeBorder(KitTone.copper.color.opacity(0.55)))
            .focused($isEditing)
            .onChange(of: isEditing) { desktop.isEditingText = isEditing }
            .onDisappear { desktop.isEditingText = false }
            .accessibilityIdentifier("desktopAsk.exactText")
            HStack(spacing: 10) {
                Text("\(text.count) characters").monospacedDigit()
                if text.last == "." {
                    Button("Remove Full Stop") { desktop.retype(String(text.dropLast())) }
                } else if let last = text.last, last.isLetter || last.isNumber {
                    Button("Add Full Stop") { desktop.retype(text + ".") }
                }
            }
            .buttonStyle(.link)
            .font(.callout).foregroundStyle(palette.textSecondary.color)
        }
    }
}
