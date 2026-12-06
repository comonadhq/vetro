import SwiftUI

struct RemoteAccessSection: View {
    let store: WorkspaceStore
    let onUpgrade: (UpgradePromptReason) -> Void

    var body: some View {
        Section("Remote Access") {
            NavigationLink {
                TailnetPageView(store: store, onUpgrade: onUpgrade)
            } label: {
                LabeledContent {
                    Text(store.tailnetPageStatus().word)
                } label: {
                    Label("Tailscale", systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
        }
    }
}
