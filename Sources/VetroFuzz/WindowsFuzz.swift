import CoreProtocol
import Foundation

struct WindowsFuzz {
    static let streamSalt: UInt64 = 0xB020_0250_2026_1224

    private static let titles = ["Inbox", "Größe", "保存", "🙂", " ", ""]

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let first = try WindowIdentity(windowID: 11, ownerPID: 400, catalogRevision: 4)
        let second = try WindowIdentity(windowID: 12, ownerPID: 401, catalogRevision: 4)
        let window = try WindowDescriptor(
            identity: first,
            title: "Inbox",
            applicationName: "Mail",
            bundleID: "com.example.mail",
            availability: .visible
        )
        let board = try WindowBoard(
            revision: 4,
            layout: .two(11, 12),
            windows: [BoardWindow(window: window, displayID: 1)]
        )
        let messages: [ControlMessage] = [
            .windows(.list(requestID: requestID)),
            .windows(.listed(requestID: requestID, .board(board))),
            .windows(.listed(requestID: requestID, .blocked(.screenLocked))),
            .windows(.arrange(requestID: requestID, displayID: 1, .two(first, second))),
            .windows(.arrange(requestID: requestID, displayID: 1, .bringHere(first))),
            .windows(.arranged(requestID: requestID, .refused(.tooLarge, windowID: 11))),
            .windows(.arranged(requestID: requestID, .blocked(.viewOnly))),
            .blackScreens(.set(requestID: requestID, isOn: true)),
            .blackScreens(.state(isOn: true)),
            .blackScreens(.refused(requestID: requestID, .screensStillShow)),
            .leaveField(.leave(number: 1)),
            .leaveField(.ended(number: 1, .stillOpen))
        ]
        seeds = try messages.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        guard let message = try? generatedBoard(rng: &rng),
              let encoded = try? message.encode(),
              let decoded = try? ControlMessage.decode(encoded),
              decoded == message
        else {
            preconditionFailure("Windows ControlMessage failed round-trip.")
        }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        var bytes = seeds[rng.nextIndex(below: seeds.count)]
        for _ in 0 ... rng.nextIndex(below: 4) {
            bytes[rng.nextIndex(below: bytes.count)] = UInt8(truncatingIfNeeded: rng.next())
        }
        guard let message = try? ControlMessage.decode(Data(bytes)) else {
            return 0
        }
        guard (try? message.encode()) != nil else {
            preconditionFailure("Decoded windows ControlMessage failed to encode.")
        }
        return 1
    }

    private func generatedBoard(rng: inout SplitMix64) throws -> ControlMessage {
        let count = rng.nextIndex(below: WindowBoardLimits.maxWindows + 1)
        var windows: [BoardWindow] = []
        for index in 0 ..< count {
            let window = try WindowDescriptor(
                identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 400, catalogRevision: 4),
                title: Self.titles[rng.nextIndex(below: Self.titles.count)],
                applicationName: "App \(index)",
                bundleID: (rng.next() & 1) == 0 ? "com.example.app" : nil,
                availability: .visible
            )
            windows.append(BoardWindow(window: window, displayID: UInt32(rng.nextIndex(below: 4))))
        }
        let layouts: [WindowLayout] = [.none, .one(1), .two(1, 2)]
        let board = try WindowBoard(
            revision: 1 + UInt64(rng.nextIndex(below: 1000)),
            layout: layouts[rng.nextIndex(below: layouts.count)],
            windows: windows
        )
        return .windows(.listed(requestID: UUID(), .board(board)))
    }
}
