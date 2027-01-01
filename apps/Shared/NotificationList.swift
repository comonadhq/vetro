import SwiftUI

struct NotificationList: View {
    let history: NotificationHistory
    var names: [String: String] = [:]
    var waiting: Set<UUID>?
    var hidden: UUID?
    var open: (HistoryRow) -> (() -> Void)? = { _ in nil }

    @State private var now = Date.now
    @State private var newItems: Set<UUID> = []
    @Environment(\.calendar) private var calendar

    private var nextEnd: Date? {
        history.entries.compactMap(\.endsAt).filter { $0 > now }.min()
    }

    private var emptyText: LocalizedStringResource {
        #if os(macOS)
            "Sessions and requests of your devices appear here."
        #else
            "Questions from your Macs appear here."
        #endif
    }

    var body: some View {
        Group {
            if history.entries.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "bell", description: Text(emptyText))
            } else {
                list
            }
        }
        .accessibilityIdentifier("notifications.list")
        .onChange(of: history.entries.first?.id, initial: true) {
            newItems = newItems.intersection(history.entries.map(\.id))
            newItems.formUnion(history.entries.filter(\.unread).map(\.id))
            history.markRead()
        }
        .task(id: nextEnd) {
            now = .now
            while let end = nextEnd, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(end.timeIntervalSinceNow, 60)))
                now = .now
            }
        }
    }

    private var list: some View {
        let shown = history.entries.filter { hidden == nil || $0.reference != hidden }
        let rows = HistoryRow.rows(of: shown, waiting: waiting, at: now)
        let questions = rows.filter { $0.state == .waiting }
        let days = Dictionary(grouping: rows.filter { $0.state != .waiting }) { calendar.startOfDay(for: $0.date) }
        return List {
            if !questions.isEmpty {
                Section {
                    ForEach(questions) { row in item(row) }
                } header: {
                    Text("Waiting for You").textCase(nil)
                }
            }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(days[day] ?? []) { row in item(row) }
                } header: {
                    Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                        .textCase(nil)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(KitPalette.standard.canvas.color)
        #else
        .listStyle(.inset)
        #endif
    }

    private func item(_ row: HistoryRow) -> some View {
        button(for: row)
        #if os(iOS)
            .listRowBackground(KitPalette.standard.card.color)
        #endif
    }

    @ViewBuilder
    private func button(for row: HistoryRow) -> some View {
        if let action = open(row) {
            Button(action: action) {
                content(of: row, opens: true).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(row.state == .waiting ? Text("Opens the request. It sends no answer.") : Text(""))
            .accessibilityIdentifier("notifications.row")
        } else {
            content(of: row, opens: false).accessibilityElement(children: .combine)
        }
    }

    private func content(of row: HistoryRow, opens: Bool) -> some View {
        let color = tint(row)
        return HStack(spacing: 12) {
            Image(systemName: row.event.icon)
                .foregroundStyle(color)
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.12), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body.weight(.medium))
                Text(verbatim: row.detail(name: row.peer.flatMap { names[$0] }))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if newItems.contains(row.id) {
                Circle().fill(KitTint.blue.color).frame(width: 7, height: 7).accessibilityLabel("Unread")
            }
            if opens {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 5)
    }

    private func tint(_ row: HistoryRow) -> Color {
        guard row.state != .unfinished else { return .secondary }
        return switch row.event {
        case .connected, .requested, .question, .alert: KitTint.blue.color
        case .needsMac: KitTone.caution.color
        case .approved, .jobFinished: KitTone.ready.color
        case .denied, .failed: KitPalette.standard.textDestructive.color
        case .disconnected, .expired, .withdrawn, .changed, .jobEnded, .promptClosed: .secondary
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
