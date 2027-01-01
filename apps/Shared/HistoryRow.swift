import Foundation

struct HistoryRow: Equatable, Identifiable {
    enum State: Equatable {
        case waiting, unfinished, past
    }

    let id: UUID
    let event: SessionEvent
    let reference: UUID?
    let peer: String?
    let date: Date
    let endsAt: Date?
    let length: TimeInterval?
    let state: State

    private init(_ entry: HistoryEntry, length: TimeInterval?, state: State) {
        id = entry.id
        event = entry.event
        reference = entry.reference
        peer = entry.peer
        date = entry.date
        endsAt = entry.endsAt
        self.length = length
        self.state = state
    }

    static func rows(of entries: [HistoryEntry], waiting: Set<UUID>?, at now: Date) -> [Self] {
        let changes = entries.filter { $0.event == .connected || $0.event == .disconnected }
        let sessions = zip(changes, changes.dropFirst()).filter { end, start in
            end.event == .disconnected && start.event == .connected && end.peer == start.peer
        }
        let ends = Set(sessions.map { end, _ in end.id })
        let lengths = Dictionary(
            sessions.map { end, start in (start.id, end.date.timeIntervalSince(start.date)) },
            uniquingKeysWith: { first, _ in first }
        )
        let answers = Dictionary(
            entries.compactMap { entry in entry.reference.map { ($0, entry) } },
            uniquingKeysWith: { newer, older in newer.event.asks && !older.event.asks ? older : newer }
        )
        return entries.compactMap { entry in
            let isAnswer = entry.reference.map { answers[$0]?.id == entry.id } ?? true
            guard isAnswer, !ends.contains(entry.id) else { return nil }
            return Self(entry, length: lengths[entry.id], state: standing(of: entry, waiting: waiting, at: now))
        }
    }

    private static func standing(of entry: HistoryEntry, waiting: Set<UUID>?, at now: Date) -> State {
        guard entry.event.asks, let waiting else { return .past }
        if let reference = entry.reference, waiting.contains(reference) { return .waiting }
        if entry.event == .alert, let endsAt = entry.endsAt, endsAt > now { return .waiting }
        return .unfinished
    }

    var title: LocalizedStringResource {
        if length != nil { return "Session" }
        return state == .unfinished ? event.titleWithNoEnd : event.title
    }

    func detail(name: String?, locale: Locale = .current, calendar: Calendar = .current) -> String {
        let time = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
        let duration = length.map { length in
            let units: Set<Duration.UnitsFormatStyle.Unit> = length < 60 ? [.seconds] : [.hours, .minutes]
            return Duration.seconds(length).formatted(.units(allowed: units, width: .wide).locale(locale))
        }
        return [name, date.formatted(time), duration].compactMap(\.self).joined(separator: " · ")
    }
}
