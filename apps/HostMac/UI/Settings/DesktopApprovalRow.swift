import SwiftUI

private let palette = KitPalette.standard

struct DesktopApprovalRow: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var confirming = false

    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "hand.raised", tint: .blue),
            title: "Ask for Approval",
            subtitle: options.approval == .every ? "Nothing runs on this Mac before you approve it."
                : "Known steps that you can take back run at once. Files, web pages and other controls still ask."
        ) {
            Picker("Ask for Approval", selection: Binding(
                get: { options.approval },
                set: { choice in
                    guard choice != options.approval else { return }
                    if choice == .destructive {
                        confirming = true
                    } else {
                        _ = options.change(to: choice, by: DesktopHand(), on: mac)
                    }
                }
            )) {
                ForEach(DesktopPreferences.Approval.allCases, id: \.self) { choice in
                    Text(verbatim: choice.title).tag(choice)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
            .accessibilityIdentifier("ask.approval")
        }
        .sheet(isPresented: $confirming) {
            DesktopApprovalConsent {
                guard options.change(to: .destructive, by: $0, on: mac) else { return false }
                confirming = false
                return true
            } cancel: {
                confirming = false
            }
        }
    }
}

struct DesktopApprovalConsent: View {
    let allow: (DesktopHand) -> Bool
    let cancel: () -> Void
    @State private var refused = false

    private static let facts = [
        (
            "bolt",
            "These steps then run at once: open apps, move windows, scroll, open a web address you name, change "
                + "switches, use buttons that Vetro knows and add your words to a field."
        ),
        (
            "hand.raised",
            "Vetro still asks before a step that can lose work or that it does not know, before a web search and "
                + "before it moves files. Delete, Send and Pay stay with you."
        ),
        ("iphone", "A phone or a connected tool needs your approval for each step."),
        ("waveform", "With the microphone on, a voice nearby can start the steps that run at once.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ask Only Before Destructive Steps?").font(.headline)
            ForEach(Self.facts, id: \.0) { symbol, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol).foregroundStyle(palette.textAction.color).frame(width: 20)
                        .accessibilityHidden(true)
                    Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
                }
            }
            if refused {
                Label(DesktopTalk.Notice.notByHand.text, systemImage: "exclamationmark.bubble")
                    .font(.callout.weight(.medium))
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.kit()).keyboardShortcut(.cancelAction)
                Button("Ask Less Often") { refused = !allow(DesktopHand()) }
                    .buttonStyle(.kit(.consent))
                    .accessibilityIdentifier("ask.approval.confirm")
            }
        }
        .kitWindow(width: 450)
    }
}
