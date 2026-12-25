import SwiftUI

private let palette = KitPalette.standard

struct AskSection: View {
    let controller: HostSessionController
    @State private var isAsking = false

    private var line: String {
        controller.ask.isOn ? "On. Ask finds a control by its name." : "Off. This Mac reads no screen for Ask."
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
            text: "You write the name of a button, a tab or a switch on your phone. This Mac finds it in the front "
                + "window. Nothing happens before you approve the step on your phone."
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
        (
            "desktopcomputer",
            "The names stay on this Mac. It compares them with your words here, with no AI and no internet."
        ),
        ("iphone", "Your phone gets only the app and the controls that it must show you."),
        (
            "hand.raised",
            "This Mac does only steps that it knows, such as a tab, a menu, a switch or Next Page. For each other "
                + "button, your phone shows the place and you tap it."
        ),
        (
            "nosign",
            "Ask never works in System Settings and in the terminals and password apps that Vetro knows."
        ),
        (
            "exclamationmark.triangle",
            "The name of a button can hide what it does. Look at each step before you approve it."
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
