import Foundation
import Testing
@testable import VetroClient

@Suite("The rows of the notification list")
struct HistoryRowTests {
    struct Shown: Equatable {
        let event: SessionEvent
        let state: HistoryRow.State
        var minutes: Double?
    }

    struct Example: CustomTestStringConvertible {
        let testDescription: String
        let entries: [HistoryEntry]
        var waiting: Set<UUID>? = []
        let rows: [Shown]
    }

    private static let (studio, laptop) = ("studio", "laptop")
    private static let request = UUID()
    private static let start = Date(timeIntervalSince1970: 1_800_004_620)

    private static func entry(
        _ event: SessionEvent,
        _ minutes: Double,
        of peer: String? = studio,
        reference: UUID? = nil,
        until end: Double? = nil
    ) -> HistoryEntry {
        HistoryEntry(
            id: UUID(),
            event: event,
            reference: reference,
            peer: peer,
            date: start.addingTimeInterval(minutes * 60),
            endsAt: end.map { start.addingTimeInterval($0 * 60) },
            unread: false
        )
    }

    private static let examples = [
        Example(
            testDescription: "The start and the end of a Session are one row",
            entries: [entry(.disconnected, 24), entry(.connected, 0)],
            rows: [Shown(event: .connected, state: .past, minutes: 24)]
        ),
        Example(
            testDescription: "An open Session has no length",
            entries: [entry(.connected, 30), entry(.disconnected, 24), entry(.connected, 0)],
            rows: [Shown(event: .connected, state: .past), Shown(event: .connected, state: .past, minutes: 24)]
        ),
        Example(
            testDescription: "Two Macs do not join",
            entries: [entry(.disconnected, 24, of: laptop), entry(.connected, 0)],
            rows: [Shown(event: .disconnected, state: .past), Shown(event: .connected, state: .past)]
        ),
        Example(
            testDescription: "A request inside a Session does not split it",
            entries: [entry(.disconnected, 24), entry(.approved, 9, reference: request), entry(.connected, 0)],
            rows: [Shown(event: .approved, state: .past), Shown(event: .connected, state: .past, minutes: 24)]
        ),
        Example(
            testDescription: "An alert, its request and its end are one row",
            entries: [
                entry(.denied, 2, reference: request), entry(.requested, 1, reference: request),
                entry(.alert, 0, reference: request, until: 90)
            ],
            waiting: [request],
            rows: [Shown(event: .denied, state: .past)]
        ),
        Example(
            testDescription: "A late alert does not open a finished request again",
            entries: [
                entry(.alert, 3, reference: request, until: 90), entry(.requested, 2, reference: request),
                entry(.denied, 1, reference: request)
            ],
            rows: [Shown(event: .denied, state: .past)]
        ),
        Example(
            testDescription: "A request that is open waits, and another one is unfinished",
            entries: [entry(.requested, 2, reference: request), entry(.question, 1, reference: UUID())],
            waiting: [request],
            rows: [Shown(event: .requested, state: .waiting), Shown(event: .question, state: .unfinished)]
        ),
        Example(
            testDescription: "An alert waits only until its end",
            entries: [
                entry(.alert, 2, reference: UUID(), until: 61), entry(.alert, 1, reference: UUID(), until: 60),
                entry(.alert, 0, reference: UUID())
            ],
            rows: [
                Shown(event: .alert, state: .waiting), Shown(event: .alert, state: .unfinished),
                Shown(event: .alert, state: .unfinished)
            ]
        ),
        Example(
            testDescription: "The Mac cannot say who waits",
            entries: [entry(.requested, 1, reference: request), entry(.alert, 0, reference: UUID(), until: 90)],
            waiting: nil,
            rows: [Shown(event: .requested, state: .past), Shown(event: .alert, state: .past)]
        )
    ]

    @Test("One Session or one request is one row with its state [control:history-rows]", arguments: examples)
    func eachThingIsOneRow(example: Example) {
        let now = Self.start.addingTimeInterval(3600)
        let rows = HistoryRow.rows(of: example.entries, waiting: example.waiting, at: now)
        let shown = rows.map { row in
            Shown(event: row.event, state: row.state, minutes: row.length.map { $0 / 60 })
        }
        #expect(shown == example.rows)
        #expect(rows.map(\.date) == rows.map(\.date).sorted(by: >))
    }

    @Test("A row says what happened, on which Mac, when and for how long [control:history-row-words]")
    func rowSaysWhatHappened() throws {
        let entries = [
            Self.entry(.question, 40, reference: UUID()), Self.entry(.needsMac, 39, reference: UUID()),
            Self.entry(.requested, 38, reference: UUID()), Self.entry(.disconnected, 24), Self.entry(.connected, 0)
        ]
        let rows = HistoryRow.rows(of: entries, waiting: [], at: Self.start)
        #expect(rows.map(\.title.key) == [
            "A window asked a question", "Action was needed on the Mac", "Request ended with no result", "Session"
        ])
        let session = try #require(rows.last)
        #expect(Self.detail(of: session, name: "Studio Mac") == "Studio Mac · 09:17 · 24 minutes")
        #expect(Self.detail(of: session, name: nil) == "09:17 · 24 minutes")

        let short = [Self.entry(.disconnected, 0.5), Self.entry(.connected, 0)]
        let row = try #require(HistoryRow.rows(of: short, waiting: [], at: Self.start).first)
        #expect(Self.detail(of: row, name: "Studio Mac") == "Studio Mac · 09:17 · 30 seconds")
    }

    @Test("An entry of an older version has no Mac and shows only its time [control:history-old-entries]")
    @MainActor
    func oldEntriesStay() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let saved = """
        [{"id":"6B0E3C5C-6C0B-4E0B-9E43-0B1B5C1D2E3F","event":"requested",
          "reference":"0F8FAD5B-D9CB-469F-A165-70867728950E","date":790000000,"unread":true}]
        """
        defaults.set(Data(saved.utf8), forKey: "uk.co.comonad.vetro.notificationHistory.v1")
        let history = NotificationHistory(defaults: defaults)
        let entry = try #require(history.entries.first)
        #expect(entry.peer == nil && entry.endsAt == nil && entry.unread)
        let row = try #require(HistoryRow.rows(of: history.entries, waiting: [], at: .now).first)
        #expect(row.state == .unfinished)
        #expect(Self.detail(of: row, name: nil) == "12:26")
    }

    @Test("The entries of a removed Mac go away, and those of the other Mac stay [control:history-forget-mac]")
    @MainActor
    func removedMacLeavesNoEntry() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let history = NotificationHistory(defaults: defaults)
        history.record(.connected, of: Self.studio)
        history.record(.requested, of: nil, reference: UUID())
        history.record(.alert, of: Self.laptop, reference: UUID(), until: Self.start)
        history.record(.disconnected, of: Self.studio)

        history.forget(Self.studio)
        #expect(history.entries.map(\.peer) == [Self.laptop])
        #expect(NotificationHistory(defaults: defaults).entries == history.entries)
        history.forget(Self.studio)
        #expect(history.entries.map(\.event) == [.alert])
    }

    private static func detail(of row: HistoryRow, name: String?) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return row.detail(name: name, locale: Locale(identifier: "en_GB"), calendar: calendar)
    }
}
