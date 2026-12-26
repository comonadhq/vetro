import Foundation

struct WidgetMacReading: Codable, Equatable, Sendable {
    let processorPermille: UInt16?
    let memoryAvailableBytes: UInt64
    let diskAvailableBytes: UInt64
    let diskTotalBytes: UInt64
    let batteryPercent: UInt8?
    let isCharging: Bool
    let readAtUnixSeconds: Int64

    var freeDiskShare: Double? {
        diskTotalBytes == 0 ? nil : min(1, Double(diskAvailableBytes) / Double(diskTotalBytes))
    }
}

struct WidgetMacStatusRecord: Codable, Equatable, Sendable {
    static let samplePauseSeconds: Int64 = 60

    enum Refusal: String, Codable, Sendable {
        case removedFromHost
        case hostTooOld
        case otherVersion
        case noPlan
    }

    enum Change: Equatable, Sendable {
        case reading(WidgetMacReading)
        case noAnswer(atUnixSeconds: Int64)
        case refused(Refusal, atUnixSeconds: Int64)
    }

    private(set) var reading: WidgetMacReading?
    private(set) var noAnswerAtUnixSeconds: Int64?
    private(set) var refusal: Refusal?

    func takesSample(at seconds: Int64) -> Bool {
        guard let reading, noAnswerAtUnixSeconds == nil else {
            return true
        }
        return abs(seconds - reading.readAtUnixSeconds) >= Self.samplePauseSeconds
    }

    mutating func apply(_ change: Change) {
        switch change {
        case let .reading(reading):
            self = Self(reading: reading)
        case let .noAnswer(atUnixSeconds):
            noAnswerAtUnixSeconds = atUnixSeconds
        case let .refused(.hostTooOld, atUnixSeconds) where reading != nil:
            noAnswerAtUnixSeconds = atUnixSeconds
        case let .refused(refusal, _):
            self = Self(refusal: refusal)
        }
    }
}

enum WidgetMacState: Equatable, Sendable {
    case noMac
    case chooseMac
    case refused(hostID: UUID, WidgetMacStatusRecord.Refusal)
    case status(WidgetMacStatus)
}

struct WidgetMacStatus: Equatable, Sendable {
    enum Note: Equatable, Sendable {
        case none
        case oldNumbers
        case noAnswer
    }

    let hostID: UUID
    let kind: MacDeviceKind?
    let reading: WidgetMacReading?
    let isOld: Bool
    let note: Note
}

struct WidgetMacEntry: Equatable, Sendable {
    let date: Date
    let state: WidgetMacState
}

enum WidgetMacTimeline {
    static let freshSeconds: Int64 = 1800
    static let clockToleranceSeconds: Int64 = 60

    static func entries(
        payload: WidgetSnapshotPayload,
        selectedID: UUID?,
        record: (UUID) -> WidgetMacStatusRecord,
        now: Date,
        calendar: Calendar = .current
    ) -> [WidgetMacEntry] {
        guard let host = host(in: payload, selectedID: selectedID) else {
            return [WidgetMacEntry(date: now, state: payload.hosts.isEmpty ? .noMac : .chooseMac)]
        }
        let kind = payload.hosts.count > 1 ? host.kind : nil
        let record = record(host.id)
        return dates(for: record, now: now, calendar: calendar).map { date in
            WidgetMacEntry(date: date, state: state(of: host.id, kind: kind, record: record, at: date))
        }
    }

    static func host(in payload: WidgetSnapshotPayload, selectedID: UUID?) -> WidgetHostSnapshot? {
        if let selectedID {
            return payload.host(withID: selectedID) ?? (payload.hosts.count == 1 ? payload.hosts.first : nil)
        }
        return payload.hosts.count == 1 ? payload.hosts.first : nil
    }

    static func state(
        of hostID: UUID,
        kind: MacDeviceKind?,
        record: WidgetMacStatusRecord,
        at date: Date
    ) -> WidgetMacState {
        if let refusal = record.refusal {
            return .refused(hostID: hostID, refusal)
        }
        let seconds = Int64(date.timeIntervalSince1970)
        let isOld = record.reading.map { !isFresh($0.readAtUnixSeconds, at: seconds) } ?? false
        let hasNoAnswer = record.noAnswerAtUnixSeconds.map { isFresh($0, at: seconds) } ?? false
        return .status(WidgetMacStatus(
            hostID: hostID,
            kind: kind,
            reading: record.reading,
            isOld: isOld,
            note: hasNoAnswer ? .noAnswer : isOld ? .oldNumbers : .none
        ))
    }

    private static func isFresh(_ recordedAt: Int64, at seconds: Int64) -> Bool {
        (-clockToleranceSeconds ..< freshSeconds).contains(seconds - recordedAt)
    }

    private static func dates(for record: WidgetMacStatusRecord, now: Date, calendar: Calendar) -> [Date] {
        let changes = [record.reading?.readAtUnixSeconds, record.noAnswerAtUnixSeconds]
            .compactMap(\.self)
            .map { Date(timeIntervalSince1970: TimeInterval($0 + freshSeconds)) }
        let midnight = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 0, second: 0),
            matchingPolicy: .nextTime
        )
        let later = Set(changes + [midnight].compactMap(\.self)).filter { $0 > now }
        return [now] + later.sorted()
    }
}

struct WidgetMacStatusStore: Sendable {
    static let keyPrefix = "uk.co.comonad.vetro.widget.status.v1."

    var backend: any WidgetSnapshotBackend = AppGroupWidgetSnapshotBackend()

    func record(for hostID: UUID) -> WidgetMacStatusRecord {
        guard let data = try? backend.readData(forKey: Self.key(hostID)),
              let record = try? JSONDecoder().decode(WidgetMacStatusRecord.self, from: data)
        else {
            return WidgetMacStatusRecord()
        }
        return record
    }

    func apply(_ change: WidgetMacStatusRecord.Change, to hostID: UUID) throws(WidgetSnapshotError) {
        var record = record(for: hostID)
        record.apply(change)
        guard let data = try? JSONEncoder().encode(record) else {
            throw .writeFailed("The status record failed to encode.")
        }
        try backend.writeData(data, forKey: Self.key(hostID))
    }

    func remove(_ hostID: UUID) throws(WidgetSnapshotError) {
        try backend.removeData(forKey: Self.key(hostID))
    }

    private static func key(_ hostID: UUID) -> String {
        keyPrefix + hostID.uuidString
    }
}
