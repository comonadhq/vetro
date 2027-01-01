import CoreProtocol
import SwiftUI

struct NotificationsButton: View {
    let store: WorkspaceStore
    var closeThen: (@escaping () -> Void) -> Void = { $0() }
    @State private var isPresented = false
    @State private var chosen: HistoryRow?
    @State private var opensAlerts = false
    @State private var stripFrame: CGRect?

    private var askingCard: ApprovalCard? {
        store.approvalCard.flatMap { $0.phase == .asking ? $0 : nil }
    }

    var body: some View {
        let sheetSpace = "notifications.sheet"
        Button { isPresented = true } label: {
            NotificationsLabel(history: store.history)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("notifications.open")
        .closingSheet(isPresented: $isPresented, onDismiss: openWhatWasChosen) {
            NavigationStack {
                if !store.faceIDLockController.shouldBlockVideoFrames {
                    NotificationList(
                        history: store.history,
                        names: store.macNames,
                        waiting: store.openQuestions,
                        hidden: askingCard?.id,
                        open: { opening($0) }
                    )
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if store.history.entries.isEmpty, store.canTurnOnAlerts {
                            alertsRow
                        }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let card = askingCard {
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
                            frame: askingCard == nil ? nil : stripFrame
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

    private func opening(_ row: HistoryRow) -> (() -> Void)? {
        guard store.mac(of: row) != nil else { return nil }
        return {
            chosen = row
            isPresented = false
        }
    }

    private func openWhatWasChosen() {
        if let row = chosen {
            chosen = nil
            closeThen { store.openHistory(row) }
        } else if opensAlerts {
            opensAlerts = false
            closeThen { store.openAlertSettings() }
        }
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
