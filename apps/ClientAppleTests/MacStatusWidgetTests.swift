import Foundation
import Testing
@testable import VetroClient

@Suite("Mac Status Widget")
struct MacStatusWidgetTests {
    private static let hostID = UUID(uuid: (1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1))
    private static let readAt: Int64 = 1_800_000_000

    struct AgeCase: Sendable {
        let age: Int64
        var failureAge: Int64?
        let isOld: Bool
        let note: WidgetMacStatus.Note
    }

    @Test("Numbers and No Answer get old after 30 minutes [control:widget-status-state]", arguments: [
        AgeCase(age: 1799, isOld: false, note: .none),
        AgeCase(age: 1800, isOld: true, note: .oldNumbers),
        AgeCase(age: -60, isOld: false, note: .none),
        AgeCase(age: -61, isOld: true, note: .oldNumbers),
        AgeCase(age: 100, failureAge: 50, isOld: false, note: .noAnswer),
        AgeCase(age: 2000, failureAge: 1900, isOld: true, note: .noAnswer),
        AgeCase(age: 4000, failureAge: 1900, isOld: true, note: .oldNumbers)
    ])
    func states(sample: AgeCase) {
        var record = WidgetMacStatusRecord()
        record.apply(.reading(Self.reading()))
        if let failureAge = sample.failureAge {
            record.apply(.noAnswer(atUnixSeconds: Self.readAt + failureAge))
        }
        let date = Date(timeIntervalSince1970: TimeInterval(Self.readAt + sample.age))
        let state = WidgetMacTimeline.state(of: Self.hostID, kind: nil, record: record, at: date)
        guard case let .status(status) = state else {
            Issue.record("Expected a status, got \(state)")
            return
        }
        #expect(status.isOld == sample.isOld)
        #expect(status.note == sample.note)
        #expect(status.reading == Self.reading())
    }

    @Test("A refusal deletes the reading, and a reading ends a refusal and a failure [control:widget-status-record]")
    func record() throws {
        let store = WidgetMacStatusStore(backend: InMemoryWidgetSnapshotBackend())
        try store.apply(.reading(Self.reading()), to: Self.hostID)
        try store.apply(.noAnswer(atUnixSeconds: Self.readAt + 5), to: Self.hostID)
        #expect(store.record(for: Self.hostID).reading == Self.reading())
        try store.apply(.refused(.removedFromHost, atUnixSeconds: Self.readAt), to: Self.hostID)
        let refused = store.record(for: Self.hostID)
        #expect(refused.reading == nil)
        #expect(refused.refusal == .removedFromHost)
        #expect(WidgetMacTimeline.state(of: Self.hostID, kind: nil, record: refused, at: Date())
            == .refused(hostID: Self.hostID, .removedFromHost))
        try store.apply(.reading(Self.reading()), to: Self.hostID)
        #expect(store.record(for: Self.hostID).refusal == nil)
        try store.remove(Self.hostID)
        #expect(store.record(for: Self.hostID) == WidgetMacStatusRecord())
    }

    @Test("A Mac that gave a reading before cannot be too old, so its reading stays [control:widget-status-too-old]")
    func tooOldKeepsAReading() {
        var record = WidgetMacStatusRecord()
        record.apply(.refused(.hostTooOld, atUnixSeconds: Self.readAt))
        #expect(record.refusal == .hostTooOld)
        record.apply(.reading(Self.reading()))
        record.apply(.refused(.hostTooOld, atUnixSeconds: Self.readAt + 9))
        #expect(record.reading == Self.reading())
        #expect(record.refusal == nil)
        #expect(record.noAnswerAtUnixSeconds == Self.readAt + 9)
    }

    @Test("Each widget keeps its kind, so a widget that a person placed goes on to work", arguments: [
        ("VetroHostWidget", "uk.co.comonad.vetro.widget.host"),
        ("VetroStatusWidget", "uk.co.comonad.vetro.widget.status")
    ])
    func widgetKeepsItsKind(name: String, kind: String) throws {
        let widgets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "ClientApple/Widgets", directoryHint: .isDirectory)
        let source = try String(contentsOf: widgets.appending(path: "\(name).swift"), encoding: .utf8)
        let bundle = try String(contentsOf: widgets.appending(path: "VetroWidgetsBundle.swift"), encoding: .utf8)
        #expect(source.contains("static let kind = \"\(kind)\""))
        #expect(bundle.contains("\(name)()"))
    }

    @Test("The battery symbol shows the level", arguments: [
        (UInt8(4), "battery.0percent"), (30, "battery.25percent"), (50, "battery.50percent"),
        (80, "battery.75percent"), (100, "battery.100percent")
    ])
    func batterySymbol(percent: UInt8, symbol: String) {
        #expect(WidgetMacNumbers.batterySymbol(percent, isCharging: false) == symbol)
        #expect(WidgetMacNumbers.batterySymbol(percent, isCharging: true) == "battery.100percent.bolt")
    }

    @Test("One Mac needs no choice, and the widget never guesses between two [control:widget-status-choice]")
    func choice() {
        let first = Self.host(Self.hostID, kind: .laptop)
        let second = Self.host(UUID(), kind: .studio)
        #expect(entries([]).map(\.state) == [.noMac])
        #expect(entries([first, second]).map(\.state) == [.chooseMac])
        #expect(entries([first, second], selected: UUID()).map(\.state) == [.chooseMac])
        #expect(kinds(entries([first])) == [nil])
        #expect(kinds(entries([first, second], selected: second.id)) == [.studio])
        #expect(kinds(entries([first], selected: UUID())) == [nil])
    }

    @Test("The timeline changes at the age limits and at midnight, and then it waits")
    func timeline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        var record = WidgetMacStatusRecord()
        record.apply(.reading(Self.reading()))
        record.apply(.noAnswer(atUnixSeconds: Self.readAt + 600))
        let now = Date(timeIntervalSince1970: TimeInterval(Self.readAt + 700))
        let dates = WidgetMacTimeline.entries(
            payload: Self.payload([Self.host(Self.hostID, kind: nil)]),
            selectedID: nil,
            record: { _ in record },
            now: now,
            calendar: calendar
        ).map { Int64($0.date.timeIntervalSince1970) - Self.readAt }
        #expect(dates == [700, 1800, 2400, 57600])
    }

    @Test("The numbers have three digits at most and never promise too much", arguments: [
        (212_900_000_000, "212 GB"),
        (9_990_000_000, "9.9 GB"),
        (999_900_000_000, "999 GB"),
        (1_290_000_000_000, "1.2 TB"),
        (0, "0 GB")
    ] as [(UInt64, String)])
    func diskNumbers(bytes: UInt64, text: String) {
        #expect(String(WidgetMacNumbers.disk(bytes, locale: Locale(identifier: "en_GB")).characters) == text)
    }

    @Test("The line shows the free share of the disk, and a Mac that gives no total has no line")
    func freeShare() {
        #expect(Self.reading().freeDiskShare == 0.25)
        let noTotal = WidgetMacReading(
            processorPermille: 0,
            memoryAvailableBytes: 1,
            diskAvailableBytes: 5,
            diskTotalBytes: 0,
            batteryPercent: nil,
            isCharging: false,
            readAtUnixSeconds: Self.readAt
        )
        #expect(noTotal.freeDiskShare == nil)
    }

    @Test("Memory is binary, and the time has a date when the reading is not from today")
    func memoryAndTime() throws {
        let locale = Locale(identifier: "en_GB")
        #expect(String(WidgetMacNumbers.memory(6_549_825_126, locale: locale).characters) == "6 GB")
        #expect(String(WidgetMacNumbers.memory(6_600_000_000, locale: locale).characters) == "6.1 GB")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let day = Date(timeIntervalSince1970: TimeInterval(Self.readAt))
        let today = WidgetMacNumbers.time(of: Self.reading(), at: day, locale: locale, calendar: calendar)
        let later = WidgetMacNumbers.time(of: Self.reading(), at: day + 86400, locale: locale, calendar: calendar)
        #expect(today.hasSuffix("8:00") && !today.contains("Jan"))
        #expect(later.contains("15 Jan") && later.hasSuffix("8:00"))
    }

    @Test("The date of an old reading is in the language of the person [control:widget-status-date]", arguments: [
        ("en-GB", "Jan"), ("de", "Jan"), ("es", "ene"), ("fr", "janv"), ("it", "gen"),
        ("ja", "1月"), ("ko", "1월"), ("pt-BR", "jan"), ("zh-Hans", "1月")
    ])
    func oldDate(language: String, month: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let text = WidgetMacNumbers.time(
            of: Self.reading(),
            at: Date(timeIntervalSince1970: TimeInterval(Self.readAt + 86400)),
            locale: Locale(identifier: language),
            calendar: calendar
        )
        #expect(text.contains(month) && text.contains("15") && text.contains("8:00"))
    }

    @Test("VoiceOver hears the state, the numbers and the time in one sentence each [control:widget-status-speech]")
    func speech() {
        let date = Date(timeIntervalSince1970: TimeInterval(Self.readAt + 4000))
        let status = WidgetMacStatus(
            hostID: Self.hostID,
            kind: .laptop,
            reading: Self.reading(),
            isOld: true,
            note: .oldNumbers
        )
        let time = WidgetMacNumbers.time(of: Self.reading(), at: date)
        let spoken = MacStatusSpeech.reading(of: status, at: date, hasDetails: true)
        #expect(spoken.hasPrefix("MacBook. Old Numbers. Disk, 212 gigabytes free of 848 gigabytes. Memory Available, "))
        #expect(spoken.contains("CPU Load, 12%. Battery, 80%. Charging. "))
        #expect(spoken.hasSuffix("Updated \(time)"))
        #expect(MacStatusSpeech.note(of: status, at: date) == "Old Numbers. Updated \(time)")
        #expect(!MacStatusSpeech.reading(of: status, at: date, hasDetails: false).contains("CPU"))
        let failed = WidgetMacStatus(
            hostID: Self.hostID,
            kind: nil,
            reading: Self.reading(),
            isOld: false,
            note: .noAnswer
        )
        #expect(MacStatusSpeech.reading(of: failed, at: date, hasDetails: false).hasPrefix("No Answer. Disk, "))
        let empty = WidgetMacStatus(hostID: Self.hostID, kind: nil, reading: nil, isOld: false, note: .none)
        #expect(MacStatusSpeech.reading(of: empty, at: date, hasDetails: false) == "Mac Status")
    }

    private func entries(_ hosts: [WidgetHostSnapshot], selected: UUID? = nil) -> [WidgetMacEntry] {
        Array(WidgetMacTimeline.entries(
            payload: Self.payload(hosts),
            selectedID: selected,
            record: { _ in WidgetMacStatusRecord() },
            now: Date(timeIntervalSince1970: TimeInterval(Self.readAt))
        ).prefix(1))
    }

    private func kinds(_ entries: [WidgetMacEntry]) -> [MacDeviceKind?] {
        entries.compactMap { entry -> MacDeviceKind?? in
            if case let .status(status) = entry.state { .some(status.kind) } else { nil }
        }
    }

    private static func payload(_ hosts: [WidgetHostSnapshot]) -> WidgetSnapshotPayload {
        WidgetSnapshotPayload(hosts: hosts, groups: [], updatedAtUnixSeconds: 1)
    }

    private static func host(_ id: UUID, kind: MacDeviceKind?) -> WidgetHostSnapshot {
        WidgetHostSnapshot(
            id: id,
            displayName: "Secret",
            groupID: nil,
            groupName: nil,
            powerState: .unknown,
            lastConnectedAtUnixSeconds: nil,
            updatedAtUnixSeconds: 1,
            kind: kind
        )
    }

    private static func reading() -> WidgetMacReading {
        WidgetMacReading(
            processorPermille: 129,
            memoryAvailableBytes: 6_600_000_000,
            diskAvailableBytes: 212_000_000_000,
            diskTotalBytes: 848_000_000_000,
            batteryPercent: 80,
            isCharging: true,
            readAtUnixSeconds: readAt
        )
    }
}
