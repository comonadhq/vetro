import SwiftUI

struct NotificationsButton: View {
    let store: WorkspaceStore
    @State private var isPresented = false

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
        .onChange(of: store.faceIDLockController.shouldBlockVideoFrames) { _, locked in
            if locked { isPresented = false }
        }
    }
}
