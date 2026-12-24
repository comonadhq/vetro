import SwiftUI

struct MacStartSection: View {
    let store: WorkspaceStore
    let host: PairedHostRecord

    private var own: MacStart {
        store.startChoices.macs[host.publicKeyHex] ?? MacStart()
    }

    var body: some View {
        KitSection(header: VetroFunction.startOfMac.title, footer: sentence) {
            row("Finger", of: .startFinger, selection: binding(\.finger)) {
                ForEach(StartFinger.allCases) { Text($0.title).tag(Optional($0)) }
            }
            row("Screen", of: .startView, selection: binding(\.view)) {
                ForEach(StartView.allCases) { Text($0.title).tag(Optional($0)) }
            }
        }
        .home(.startOfMac)
    }

    private var sentence: LocalizedStringResource {
        StartSentence(
            setup: store.startChoices.setup(of: host.publicKeyHex),
            isPad: UIDevice.current.userInterfaceIdiom == .pad
        ).of(host.hostName)
    }

    private func row<Choice: Hashable>(
        _ title: LocalizedStringResource,
        of function: VetroFunction,
        selection: Binding<Choice?>,
        @ViewBuilder options: () -> some View
    ) -> some View {
        KitRow(glyph: function.glyph, title: title) {
            Picker(selection: selection) {
                Text("As in Settings").tag(Choice?.none)
                options()
            } label: {
                Text(title)
            }
            .labelsHidden()
        }
    }

    private func binding<Choice>(_ path: WritableKeyPath<MacStart, Choice?>) -> Binding<Choice?> {
        Binding(
            get: { own[keyPath: path] },
            set: { choice in
                store.changeStart { $0.macs[host.publicKeyHex, default: MacStart()][keyPath: path] = choice }
            }
        )
    }
}
