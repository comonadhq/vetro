import SwiftUI

struct DesktopApprovalRow: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var confirming = false

    static let warning = """
    Vetro then opens apps, moves windows, scrolls, opens web addresses you name, changes switches, uses buttons it \
    knows and adds your words to fields at once. With the microphone on, a voice nearby can start these steps too.

    Vetro still asks before a step that can lose work or that it does not know, and before it moves files. Delete, \
    Send and Pay stay with you. A phone or a connected tool needs your approval each time.
    """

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
                    if choice == .destructive, options.approval == .every { confirming = true } else { choose(choice) }
                }
            )) {
                ForEach(DesktopPreferences.Approval.allCases, id: \.self) { choice in
                    Text(verbatim: choice.title).tag(choice)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
            .accessibilityIdentifier("ask.approval")
        }
        .alert("Ask Only Before Destructive Steps?", isPresented: $confirming) {
            Button("Ask Less Often") { choose(.destructive) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: Self.warning)
        }
    }

    private func choose(_ approval: DesktopPreferences.Approval) {
        guard approval != options.approval else { return }
        mac.interruptAsk(.stopped)
        options.approval = approval
    }
}
