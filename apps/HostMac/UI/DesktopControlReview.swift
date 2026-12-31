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
        DesktopStepCard(symbol: control.symbol, title: control.name, detail: desktop.details(control))
        if let label = desktop.request?.label {
            Label { Text(verbatim: label.value.text) } icon: { Image(systemName: "rectangle.split.3x1") }
        }
        switch action {
        case .press: Text("Press this control in \(desktop.appName ?? "the front app")?")
        case .turnOn: Text("Turn this switch on?")
        case .turnOff: Text("Turn this switch off?")
        case let .type(text):
            Text("Add exactly this text? Vetro does not press Return.")
            DesktopExactText(desktop: desktop, text: text)
        }
        if let retry = desktop.retrying {
            Text("If the list changes, look again for “\(retry)”.").foregroundStyle(palette.textSecondary.color)
        }
        if control.isInWebPage {
            Text("This control belongs to a web page.").foregroundStyle(palette.textSecondary.color)
        }
        HStack {
            DesktopApproveButton(
                title: "Approve Step",
                mac: mac,
                desktop: desktop,
                work: $work,
                action: desktop.approve
            )
            .accessibilityIdentifier("desktopAsk.approve")
            .onHover { hovering = $0 }
            .onDisappear { hovering = false }
            if !mac.ask.services.link.isPending {
                Button("Edit") { desktop.revise(on: mac) }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.revise")
            }
        }
        if !desktop.remaining.isEmpty {
            Divider()
            Text("Up next")
                .font(.callout.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(desktop.remaining.enumerated()), id: \.offset) { offset, next in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    KitStepIndex(
                        place: KitStepPlace(
                            number: desktop.number + offset + 1,
                            count: desktop.number + desktop.remaining.count
                        ),
                        state: .next
                    )
                    Text(verbatim: desktop.title(of: next)).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct DesktopExactText: View {
    let desktop: DesktopAsk
    let text: String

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
