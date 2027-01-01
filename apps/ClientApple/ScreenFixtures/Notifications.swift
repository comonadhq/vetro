#if DEBUG
    import SwiftUI

    struct NotificationsFixture: View {
        private static let studio = String(repeating: "a", count: 64)
        private static let laptop = String(repeating: "b", count: 64)

        private let question: UUID
        @State private var history: NotificationHistory

        init() {
            let (question, now) = (UUID(), Date.now)
            let (history, start) = (NotificationHistory(), now.addingTimeInterval(-93600))
            let approved = UUID()
            history.record(.connected, of: Self.studio, at: start)
            history.record(.requested, of: Self.studio, reference: approved, at: start.addingTimeInterval(600))
            history.record(.approved, of: Self.studio, reference: approved, at: start.addingTimeInterval(640))
            history.record(.disconnected, of: Self.studio, at: start.addingTimeInterval(1440))
            history.record(.requested, of: Self.laptop, reference: UUID(), at: start.addingTimeInterval(3600))
            history.record(.connected, of: Self.studio, at: now.addingTimeInterval(-300))
            history.markRead()
            history.record(.question, of: Self.studio, reference: question, at: now.addingTimeInterval(-60))
            history.record(
                .alert,
                of: Self.laptop,
                reference: UUID(),
                at: now.addingTimeInterval(-10),
                until: now.addingTimeInterval(600)
            )
            self.question = question
            _history = State(initialValue: history)
        }

        var body: some View {
            NavigationStack {
                NotificationList(
                    history: history,
                    names: [Self.studio: "Studio Mac", Self.laptop: "MacBook Pro"],
                    waiting: [question],
                    open: { _ in {} }
                )
                .navigationTitle("Notifications")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
#endif
