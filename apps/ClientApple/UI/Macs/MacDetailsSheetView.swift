import SwiftUI

struct MacDetailsSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var openPage: MacDetailsPage?
    @State private var removal = MacRemovalConfirmationState()

    init(
        store: WorkspaceStore,
        host: PairedHostRecord,
        onOpenTailnetSignIn: @escaping (TailnetSignInSheet) -> Void = { _ in }
    ) {
        self.store = store
        self.host = host
        self.onOpenTailnetSignIn = onOpenTailnetSignIn
        _openPage = State(initialValue: store.leftPages.macDetails)
    }

    private var currentHost: PairedHostRecord {
        store.pairedHosts.first { $0.publicKeyHex == host.publicKeyHex } ?? host
    }

    var body: some View {
        if let openPage {
            MacDetailsPageView(
                store: store,
                host: currentHost,
                page: openPage,
                onOpenPage: { show($0) },
                onBack: { show(nil) }
            )
        } else {
            KitSheet(verbatimTitle: currentHost.hostName, onClose: { dismiss() }, content: {
                KitScrollPage {
                    MacDetailsSections(
                        store: store,
                        host: currentHost,
                        removal: $removal,
                        onOpenTailnetSignIn: onOpenTailnetSignIn,
                        onOpenPage: { show($0) },
                        onLeave: { dismiss() }
                    )
                }
            })
        }
    }

    private func show(_ page: MacDetailsPage?) {
        openPage = page
        store.leftPages.macDetails = page
    }
}
