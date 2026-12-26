import SwiftUI

struct MacDetailsSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var onOpenTailnetSignIn: (TailnetSignInSheet) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var openPage: MacDetailsPage?
    @State private var removal = MacRemovalConfirmationState()

    private var currentHost: PairedHostRecord {
        store.pairedHosts.first { $0.publicKeyHex == host.publicKeyHex } ?? host
    }

    var body: some View {
        if let openPage {
            MacDetailsPageView(store: store, host: currentHost, page: openPage) { self.openPage = nil }
        } else {
            KitSheet(verbatimTitle: currentHost.hostName, onClose: { dismiss() }, content: {
                KitScrollPage {
                    MacDetailsSections(
                        store: store,
                        host: currentHost,
                        removal: $removal,
                        onOpenTailnetSignIn: onOpenTailnetSignIn,
                        onOpenPage: { openPage = $0 },
                        onLeave: { dismiss() }
                    )
                }
            })
        }
    }
}
