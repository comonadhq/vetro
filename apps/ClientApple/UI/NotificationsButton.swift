import SwiftUI

struct NotificationsButton: View {
    let store: WorkspaceStore
    var onOpenAlerts: (() -> Void)?
    @State private var isPresented = false
    @State private var opensAlerts = false
    @State private var stripFrame: CGRect?

    var body: some View {
        let sheetSpace = "notifications.sheet"
        Button { isPresented = true } label: {
            NotificationsLabel(history: store.history)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("notifications.open")
        .closingSheet(isPresented: $isPresented, onDismiss: openAlertsIfWanted) {
            NavigationStack {
                if !store.faceIDLockController.shouldBlockVideoFrames {
                    NotificationList(history: store.history)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if store.history.entries.isEmpty, store.canTurnOnAlerts {
                                alertsRow
                            }
                        }
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if let card = store.approvalCard, card.phase == .asking {
                                ApprovalStripView(store: store, card: card, closesPage: true)
                                    .onGeometryChange(for: CGRect.self) {
                                        $0.frame(in: .named(sheetSpace))
                                    } action: { stripFrame = $0 }
                                    .onDisappear { stripFrame = nil }
                            }
                        }
                        .overlay {
                            TouchRestView(
                                content: store.approvalCard?.id,
                                frame: store.approvalCard?.phase == .asking ? stripFrame : nil
                            )
                        }
                        .coordinateSpace(name: sheetSpace)
                        .navigationTitle("Notifications")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                ClearHistoryButton(history: store.history)
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { isPresented = false }
                            }
                        }
                }
            }
        }
        .onChange(of: store.surfaceLaunchSheetDismissal) { isPresented = false }
        .onChange(of: store.faceIDLockController.shouldBlockVideoFrames) { _, locked in
            if locked { isPresented = false }
        }
    }

    private func openAlertsIfWanted() {
        guard opensAlerts else {
            return
        }
        opensAlerts = false
        (onOpenAlerts ?? store.openAlertSettings)()
    }

    private var alertsRow: some View {
        KitCard {
            KitRow(
                glyph: VetroFunction.macAlerts.glyph,
                title: VetroFunction.macAlerts.title,
                subtitle: VetroFunction.macAlerts.sentence,
                action: {
                    opensAlerts = true
                    isPresented = false
                },
                trailing: { KitChevron() }
            )
        }
        .padding(KitMetrics.rowInset)
        .accessibilityIdentifier("notifications.alerts")
    }
}
