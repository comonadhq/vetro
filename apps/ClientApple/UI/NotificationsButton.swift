import SwiftUI

struct NotificationsButton: View {
    private static let sheetSpace = "notifications.sheet"

    let store: WorkspaceStore
    @State private var isPresented = false
    @State private var stripFrame: CGRect?

    var body: some View {
        Button { isPresented = true } label: {
            NotificationsLabel(history: store.history)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("notifications.open")
        .closingSheet(isPresented: $isPresented) {
            NavigationStack {
                if !store.faceIDLockController.shouldBlockVideoFrames {
                    NotificationList(history: store.history)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if let card = store.approvalCard, card.phase == .asking {
                                ApprovalStripView(store: store, card: card, closesPage: true)
                                    .onGeometryChange(for: CGRect.self) {
                                        $0.frame(in: .named(Self.sheetSpace))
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
                        .coordinateSpace(name: Self.sheetSpace)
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
}
