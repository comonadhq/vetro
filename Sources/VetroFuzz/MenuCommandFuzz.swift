import CoreProtocol
import Foundation

struct MenuCommandFuzz {
    static let streamSalt: UInt64 = 0xB023_0251_2026_1224

    private static let titles = ["File", "Edit", "Save As…", "保存", "Größe", "🙂", " "]

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: "Editor")
        let command = try MenuCommandName(app: app.bundleID, path: ["File", "Save"])
        let row = try MenuCommandMatch(
            command: command,
            isAvailable: true,
            shortcut: MenuShortcut(modifiers: [.command], key: "S")
        )
        let messages: [ControlMessage] = try [
            .searchMenuCommands(requestID: requestID, text: MenuSearchText("save")),
            .menuSearchAnswer(requestID: requestID, .found(MenuMatches(app: app, rows: [row], hasMore: false))),
            .menuSearchAnswer(requestID: requestID, .accessNeeded(app)),
            .runMenuCommand(requestID: requestID, surfaceRevision: 3, command),
            .menuRunResult(requestID: requestID, .inputBlocked(.passwordField))
        ]
        seeds = try messages.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        guard let message = try? generatedAnswer(rng: &rng),
              let encoded = try? message.encode(),
              let decoded = try? ControlMessage.decode(encoded),
              decoded == message
        else {
            preconditionFailure("Menu ControlMessage failed round-trip.")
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
            preconditionFailure("Decoded menu ControlMessage failed to encode.")
        }
        return 1
    }

    private func generatedAnswer(rng: inout SplitMix64) throws -> ControlMessage {
        let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: title(rng: &rng))
        var rows: [MenuCommandMatch] = []
        for index in 0 ..< rng.nextIndex(below: MenuWireLimits.maxMatches + 1) {
            let depth = 1 + rng.nextIndex(below: 5)
            var path: [String] = []
            for _ in 0 ..< depth {
                path.append(title(rng: &rng))
            }
            let shortcut = try MenuShortcut(
                modifiers: KeyModifiers(rawValue: UInt8(rng.nextIndex(below: 16))),
                key: "K"
            )
            try rows.append(MenuCommandMatch(
                command: MenuCommandName(app: app.bundleID, path: path + ["Item \(index)"]),
                isAvailable: (rng.next() & 1) == 0,
                shortcut: (rng.next() & 1) == 0 ? shortcut : nil
            ))
        }
        return try .menuSearchAnswer(
            requestID: UUID(),
            .found(MenuMatches(app: app, rows: rows, hasMore: (rng.next() & 1) == 0))
        )
    }

    private func title(rng: inout SplitMix64) -> String {
        Self.titles[rng.nextIndex(below: Self.titles.count)]
    }
}
