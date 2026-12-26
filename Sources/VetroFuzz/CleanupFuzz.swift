import CoreProtocol
import Foundation

struct CleanupFuzz {
    static let streamSalt: UInt64 = 0xB021_0244_2026_1224

    private static let names = ["com.example.tool", "Größe", "保存", "a b", "🙂", "x"]

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let item = try CleanupItem(
            path: "~/.Trash/Old",
            label: "Old",
            sizeBytes: 4096,
            changedAtSeconds: 1,
            fingerprint: 2
        )
        let skipped = try CareSkippedEntry(path: "~/Library/Caches/Open", reason: .runningApp)
        let findings = try CleanupFindings(items: [item], unlistedCount: 1, unlistedBytes: 2, skipped: [skipped])
        let disk = try CleanupDiskSpace(availableBytes: 1, totalBytes: 2)
        let app = try OpenApp(processID: 7, name: "Editor", bundleID: "a.b.c", memoryBytes: 3, canQuit: true)
        let messages: [ControlMessage] = try [
            .cleanup(.scan(requestID: requestID)),
            .cleanup(.scanEvent(requestID: requestID, .group(CleanupGroup(kind: .trash, content: .found(findings))))),
            .cleanup(.scanEvent(requestID: requestID, .ready(previewID: requestID, disk: disk))),
            .cleanup(.clean(
                requestID: requestID,
                previewID: requestID,
                CleanupSelection([CleanupChoice(kind: .trash, itemIndexes: [0, 1])])
            )),
            .cleanup(.result(requestID: requestID, CleanupResult(
                previewID: requestID,
                end: .finished,
                groups: [CleanupGroupResult(kind: .trash, removedCount: 1, removedBytes: 4096, kept: [skipped])],
                diskBefore: disk,
                diskAfter: disk
            ))),
            .openApps(.apps(requestID: requestID, OpenAppList([app]))),
            .openApps(.quit(requestID: requestID, processID: 7))
        ]
        seeds = try messages.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        guard let message = try? generatedGroup(rng: &rng),
              let encoded = try? message.encode(),
              let decoded = try? ControlMessage.decode(encoded),
              decoded == message
        else {
            preconditionFailure("Cleanup ControlMessage failed round-trip.")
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
        guard let encoded = try? message.encode(), let decoded = try? ControlMessage.decode(encoded),
              decoded == message
        else {
            preconditionFailure("Decoded cleanup ControlMessage failed round-trip.")
        }
        return 1
    }

    private func generatedGroup(rng: inout SplitMix64) throws -> ControlMessage {
        let kinds = CleanupGroupKind.allCases
        let reasons = CareDenialReason.allCases
        var items: [CleanupItem] = []
        for index in 0 ..< rng.nextIndex(below: 12) {
            let name = Self.names[rng.nextIndex(below: Self.names.count)]
            try items.append(CleanupItem(
                path: "~/Library/Caches/\(name)-\(index)",
                label: rng.next() & 1 == 0 ? name : nil,
                sizeBytes: rng.next(),
                isSizePartial: rng.next() & 1 == 0,
                changedAtSeconds: rng.next(),
                fingerprint: rng.next()
            ))
        }
        let skipped = try (0 ..< rng.nextIndex(below: 4)).map { _ in
            try CareSkippedEntry(path: "~/Library/Logs/x", reason: reasons[rng.nextIndex(below: reasons.count)])
        }
        return try .cleanup(.scanEvent(requestID: UUID(), .group(CleanupGroup(
            kind: kinds[rng.nextIndex(below: kinds.count)],
            content: .found(CleanupFindings(
                items: items,
                unlistedCount: UInt32(truncatingIfNeeded: rng.next()),
                unlistedBytes: rng.next(),
                skipped: skipped,
                unlistedSkippedCount: UInt32(truncatingIfNeeded: rng.next()),
                didStopEarly: rng.next() & 1 == 0
            ))
        ))))
    }
}
