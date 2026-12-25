import CoreProtocol

enum TransferSpeed: Equatable, Sendable {
    case atMost(bytesPerSecond: Double)
    case measured(bytesPerSecond: Double)

    static func limit(roundTrip: Duration) -> Self {
        .atMost(bytesPerSecond: Double(FileReceiveLedger.creditWindowBytes) / max(roundTrip / .seconds(1), 0.0001))
    }

    var bytesPerSecond: Double {
        switch self {
        case let .atMost(rate), let .measured(rate): max(rate, 1)
        }
    }

    func seconds(for bytes: UInt64) -> Double {
        Double(bytes) / bytesPerSecond
    }
}

struct TransferMeter: Equatable, Sendable {
    static let span = Duration.seconds(10)
    static let firstReading = Duration.seconds(2)
    static let stall = Duration.seconds(5)

    private struct Mark: Equatable {
        let time: Duration
        let sentBytes: UInt64
    }

    private(set) var speed: TransferSpeed?
    private var marks: [Mark] = []

    init(speed: TransferSpeed?) {
        self.speed = speed
    }

    mutating func add(sentBytes: UInt64, at time: Duration) {
        if let last = marks.last, time - last.time >= Self.stall {
            marks = []
        }
        marks.append(Mark(time: time, sentBytes: sentBytes))
        while marks.count > 2, time - marks[1].time >= Self.span {
            marks.removeFirst()
        }
        let first = marks[0]
        guard time - first.time >= Self.firstReading, sentBytes > first.sentBytes else {
            return
        }
        speed = .measured(bytesPerSecond: Double(sentBytes - first.sentBytes) / ((time - first.time) / .seconds(1)))
    }
}
