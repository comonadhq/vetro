import AskEngine
import SwiftUI

private let palette = KitPalette.standard

extension AskModelState {
    var line: String {
        switch self {
        case .ready:
            "Free sentences work. The AI of Apple runs on this Mac."
        case .notOnThisMac:
            "Exact names work. The AI of Apple does not run on this Mac, so free sentences do not work."
        case .turnedOff:
            "Exact names work. For free sentences, turn on Apple Intelligence in System Settings."
        case .notReady, .otherLanguage:
            "Exact names work. The AI of Apple is not ready yet, so free sentences do not work now."
        }
    }
}

struct AskSection: View {
    let controller: HostSessionController
    @State private var isAsking = false

    private var line: String {
        guard controller.ask.isOn else {
            return "Off. This Mac reads no screen for Ask."
        }
        return controller.ask.services.model?.state.line ?? AskModelState.notOnThisMac.line
    }

    var body: some View {
        KitSectionHeader(title: "Ask")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkle.magnifyingglass", tint: .purple),
                title: "Find a Step on the Screen",
                subtitle: line
            ) {
                if controller.ask.isOn {
                    Button("Turn Off") { controller.turnAsk(false) }
                        .buttonStyle(.kit())
                } else {
                    Button("Turn On...") { isAsking = true }
                        .buttonStyle(.kit(.prominent))
                }
            }
        }
        .home(.screenSteps)
        KitFooter(
            text: "You write on your phone what you want. This Mac finds one step, and an AI can find the wrong one. "
                + "Nothing happens before you approve the step on your phone."
        )
        .sheet(isPresented: $isAsking) {
            AskConsentSheet(controller: controller)
                .presentationPreventsAppTermination(false)
        }
    }
}

struct AskConsentSheet: View {
    let controller: HostSessionController
    @Environment(\.dismiss) private var dismiss

    private static let facts = [
        (
            "eye",
            "When you ask on your phone, this Mac reads the names of the buttons, links, tabs, switches and "
                + "fields in the front window. It also reads the text of an open question."
        ),
        ("eye.slash", "It reads no document, no text in a field and no password field."),
        ("desktopcomputer", "The names stay on this Mac. The AI of Apple looks at them here, with no internet."),
        ("iphone", "Your phone gets only the app and the controls that it must show you."),
        (
            "hand.raised",
            "Ask never works in terminals, password apps and System Settings. A step with a known word for send, "
                + "delete, pay, publish, install or sign out stays with your finger."
        ),
        (
            "exclamationmark.triangle",
            "The AI can be wrong, and the name of a button can hide what it does. Look at each step before you "
                + "approve it."
        )
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Let Vetro Read the Screen for Ask?")
                .font(.headline)
            ForEach(Self.facts, id: \.0) { symbol, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol)
                        .foregroundStyle(palette.textSecondary.color)
                        .frame(width: 20)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
                Button("Turn On") {
                    controller.turnAsk(true)
                    dismiss()
                }
                .buttonStyle(.kit(.prominent))
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
