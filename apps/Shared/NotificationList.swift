import SwiftUI

struct NotificationList: View {
    let history: NotificationHistory

    @State private var newItems: Set<UUID> = []
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group {
            if history.entries.isEmpty {
                ContentUnavailableView(
                    "No notifications yet",
                    systemImage: "bell",
                    description: Text("Sessions, requests and answers will appear here.")
                )
            } else {
                let days = Dictionary(grouping: history.entries) { calendar.startOfDay(for: $0.date) }
                List {
                    ForEach(days.keys.sorted(by: >), id: \.self) { day in
                        Section {
                            ForEach(days[day] ?? []) { entry in row(entry) }
                        } header: {
                            Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                                .textCase(nil)
                        }
                    }
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #else
                .listStyle(.inset)
                #endif
            }
        }
        .accessibilityIdentifier("notifications.list")
        .onChange(of: history.entries.first?.id, initial: true) {
            newItems = newItems.intersection(history.entries.map(\.id))
            newItems.formUnion(history.entries.filter(\.unread).map(\.id))
            history.markRead()
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let color = tint(entry.event)
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 12) {
            Image(systemName: entry.event.icon)
                .foregroundStyle(color)
                .font(.body.weight(.medium))
                .frame(width: 34, height: 34)
                .background(color.opacity(0.12), in: .circle)
                .accessibilityHidden(true)
            layout {
                Text(entry.event.title)
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.date, format: .dateTime.hour().minute())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if newItems.contains(entry.id) {
                Circle().fill(KitTint.blue.color).frame(width: 7, height: 7).accessibilityLabel("Unread")
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func tint(_ event: SessionEvent) -> Color {
        switch event {
        case .connected, .requested, .question, .alert: KitTint.blue.color
        case .needsMac: KitTone.caution.color
        case .approved, .jobFinished: KitTone.ready.color
        case .denied, .failed: KitPalette.standard.textDestructive.color
        default: .secondary
        }
    }
}

struct ClearHistoryButton: View {
    let history: NotificationHistory
    @State private var confirmsClear = false

    var body: some View {
        if !history.entries.isEmpty {
            Button { confirmsClear = true } label: {
                Label("Clear History", systemImage: "trash").labelStyle(.iconOnly)
            }
            .accessibilityIdentifier("notifications.clear")
            .confirmationDialog("Clear History?", isPresented: $confirmsClear) {
                Button("Clear History", role: .destructive) { history.clear() }
            }
        }
    }
}

struct NotificationsLabel: View {
    let history: NotificationHistory

    var body: some View {
        Label("Notifications", systemImage: history.hasUnread ? "bell.badge.fill" : "bell")
            .symbolRenderingMode(.palette)
            .foregroundStyle(history.hasUnread ? KitTint.blue.color : .primary, .primary)
            .accessibilityValue(history.hasUnread ? Text("Unread") : Text(verbatim: ""))
    }
}
