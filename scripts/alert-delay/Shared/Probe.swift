import Foundation

enum Probe {
    static let container = "iCloud.uk.co.comonad.vetro.alertdelay"
    static let group = "group.uk.co.comonad.vetro.alertdelay"
    static let recordType = "DelayProbe"
    static let sealedByteCount = 53
    static let alertText = "A Mac needs your answer."
}

struct Arrival: Codable, Equatable, Sendable {
    let run: String
    let number: Int
    let condition: String
    let sentAt: Date
    let arrivedAt: Date

    var delay: TimeInterval {
        arrivedAt.timeIntervalSince(sentAt)
    }
}

enum ArrivalFile {
    static func load() -> [Arrival] {
        guard let url, let data = try? Data(contentsOf: url) else {
            return []
        }
        return data.split(separator: UInt8(ascii: "\n"))
            .compactMap { try? JSONDecoder().decode(Arrival.self, from: $0) }
    }

    static func append(_ arrival: Arrival) {
        guard let url, let line = try? JSONEncoder().encode(arrival) else {
            return
        }
        if let file = try? FileHandle(forWritingTo: url) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: line + Data("\n".utf8))
            try? file.close()
        } else {
            try? (line + Data("\n".utf8)).write(to: url)
        }
    }

    static func clear() {
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Probe.group)?
            .appending(path: "arrivals.jsonl")
    }
}

struct DelaySummary: Equatable, Sendable {
    let run: String
    let condition: String
    let count: Int
    let median: TimeInterval
    let p95: TimeInterval
    let slowest: TimeInterval

    static func all(_ arrivals: [Arrival]) -> [Self] {
        Dictionary(grouping: arrivals, by: \.run).values.compactMap { rows in
            let first = Dictionary(grouping: rows, by: \.number).values.compactMap { $0.min { $0.delay < $1.delay } }
            let delays = first.map(\.delay).sorted()
            guard let slowest = delays.last, let start = rows.min(by: { $0.sentAt < $1.sentAt }) else {
                return nil
            }
            func share(_ part: Double) -> TimeInterval {
                delays[min(delays.count - 1, Int((Double(delays.count) * part).rounded(.up)) - 1)]
            }
            return Self(
                run: start.run,
                condition: start.condition,
                count: delays.count,
                median: share(0.5),
                p95: share(0.95),
                slowest: slowest
            )
        }.sorted { ($0.condition, $0.run) < ($1.condition, $1.run) }
    }
}
