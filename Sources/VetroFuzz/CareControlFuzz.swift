import CoreProtocol
import Foundation

struct CareControlFuzz {
    static let streamSalt: UInt64 = 0xB145_0002_2026_1208

    private static let mutationAlphabet: [UInt8] = [
        0, 1, 2, 3, 10, 15, 33, 34, 35, 36, 37, 38, 39, 0x2F, 0x7E, 0xFF
    ]

    private static let pathAlphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyz0123456789._-/")
    private static let appAlphabet: [Character] = Array(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .-_"
    )

    private let previewSeeds: [[UInt8]]
    private let appListSeeds: [[UInt8]]
    private let controlSeeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-3333-4444-555555555556") ?? UUID()
        let previewID = UUID(uuidString: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee") ?? UUID()
        let skipped = try CareSkippedEntry(
            path: "~/Library/Caches/com.apple.Safari",
            reason: .appleOwnedPath
        )
        previewSeeds = try Self.makePreviewSeeds(requestID: requestID, previewID: previewID, skipped: skipped)
        appListSeeds = try Self.makeAppListSeeds(requestID: requestID)
        controlSeeds = try Self.makeControlSeeds(requestID: requestID, previewID: previewID, skipped: skipped)
    }

    func roundTripGeneratedPreview(rng: inout SplitMix64) {
        let requestID = UUID()
        let previewID = UUID()
        if rng.next() & 1 == 0 {
            roundTripGeneratedCleanupPreview(requestID: requestID, previewID: previewID, rng: &rng)
        } else {
            roundTripGeneratedUninstallPreview(requestID: requestID, previewID: previewID, rng: &rng)
        }
    }

    func roundTripGeneratedAppList(rng: inout SplitMix64) {
        let count = rng.nextIndex(below: 6)
        let reasons = CareDenialReason.allCases
        var apps: [InstalledAppDescriptor] = []
        for _ in 0 ..< count {
            let name = rng.nextString(from: Self.appAlphabet, maxLength: 20)
            let bundleID: String? = rng.next() & 1 == 0
                ? "org.demo." + rng.nextString(from: Self.pathAlphabet, maxLength: 14)
                : nil
            let path = "/Applications/" + rng.nextString(from: Self.pathAlphabet, maxLength: 18) + ".app"
            let denial: CareDenialReason? = rng.next() & 1 == 0
                ? reasons[rng.nextIndex(below: reasons.count)]
                : nil
            if let app = try? InstalledAppDescriptor(
                name: name,
                bundleID: bundleID,
                bundlePath: path,
                sizeBytes: rng.next() % 2_000_000_000,
                denialReason: denial
            ) {
                apps.append(app)
            }
        }
        if let list = try? CareAppList(
            requestID: UUID(),
            apps: apps,
            omittedAppCount: UInt32(rng.next() % 50),
            didHitTimeLimit: rng.next() & 1 == 0
        ) {
            verifyRoundTrip(.careAppList(list), label: "careAppList")
        }
    }

    func decodeMutatedPreview(rng: inout SplitMix64) -> Int {
        decodeMutated(from: previewSeeds, rng: &rng, label: "carePreview")
    }

    func decodeMutatedAppList(rng: inout SplitMix64) -> Int {
        decodeMutated(from: appListSeeds, rng: &rng, label: "careAppList")
    }

    func decodeMutatedControl(rng: inout SplitMix64) -> Int {
        decodeMutated(from: controlSeeds, rng: &rng, label: "careControl")
    }

    private func roundTripGeneratedCleanupPreview(requestID: UUID, previewID: UUID, rng: inout SplitMix64) {
        let entryCount = rng.nextIndex(below: 6)
        var entries: [CleanupPreviewEntry] = []
        var totalBytes: UInt64 = 0
        for _ in 0 ..< entryCount {
            let suffix = rng.nextString(from: Self.pathAlphabet, maxLength: 32)
            let category: CareCleanupCategory = rng.next() & 1 == 0 ? .userCaches : .userLogs
            let prefix = category == .userCaches ? "~/Library/Caches/" : "~/Library/Logs/"
            let size = rng.next() % 50_000_000
            if let entry = try? CleanupPreviewEntry(path: prefix + suffix, sizeBytes: size, category: category) {
                entries.append(entry)
                totalBytes += size
            }
        }
        let reasons = CareDenialReason.allCases
        var skipped: [CareSkippedEntry] = []
        if rng.next() & 1 == 0 {
            let suffix = rng.nextString(from: Self.pathAlphabet, maxLength: 24)
            let reason = reasons[rng.nextIndex(below: reasons.count)]
            if let entry = try? CareSkippedEntry(path: "~/Library/Caches/" + suffix, reason: reason) {
                skipped.append(entry)
            }
        }
        if let payload = try? CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: entries,
            skippedEntries: skipped,
            totalBytes: totalBytes,
            omittedEntryCount: UInt32(rng.next() % 100),
            omittedSkippedCount: UInt32(rng.next() % 20),
            didHitTimeLimit: rng.next() & 1 == 0
        ) {
            verifyRoundTrip(.carePreview(.cleanup(payload)), label: "cleanupPreview")
        }
    }

    private func roundTripGeneratedUninstallPreview(requestID: UUID, previewID: UUID, rng: inout SplitMix64) {
        let appName = rng.nextString(from: Self.appAlphabet, maxLength: 24)
        let bundleID: String? = rng.next() & 1 == 0
            ? "com.example." + rng.nextString(from: Self.pathAlphabet, maxLength: 16)
            : nil
        let path = "/Applications/" + rng.nextString(from: Self.pathAlphabet, maxLength: 20) + ".app"
        let reasonIndex = rng.next() % 4
        let partialReason: CarePartialSizeReason? = switch reasonIndex {
        case 1: .timeLimit
        case 2: .unreadableEntries
        case 3: .timeLimitAndUnreadableEntries
        default: nil
        }
        if let payload = try? UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: appName,
            bundleID: bundleID,
            bundlePath: path,
            bundleSizeBytes: rng.next() % 1_000_000_000,
            partialSizeReason: partialReason,
            preservedData: CarePreservedDataKind.allCases
        ) {
            verifyRoundTrip(.carePreview(.uninstall(payload)), label: "uninstallPreview")
        }
    }

    private func verifyRoundTrip(_ message: ControlMessage, label: String) {
        if let encoded = try? message.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(encoded.count <= CareWireLimits.maxPayloadBytes, "\(label) exceeded 60 KiB cap.")
            precondition(decoded == message, "\(label) round-trip law failed.")
        } else {
            preconditionFailure("Valid \(label) failed to encode/decode.")
        }
    }

    private func decodeMutated(from pool: [[UInt8]], rng: inout SplitMix64, label: String) -> Int {
        let seed = pool[rng.nextIndex(below: pool.count)]
        let mutated = Data(rng.mutate(seed, alphabet: Self.mutationAlphabet))
        guard let decoded = try? ControlMessage.decode(mutated) else {
            return 0
        }
        do {
            let reencoded = try decoded.encode()
            let redecoded = try ControlMessage.decode(reencoded)
            precondition(redecoded == decoded, "\(label) mutated ControlMessage round-trip failed.")
        } catch {
            preconditionFailure("\(label) decoded ControlMessage failed re-encode/re-decode: \(error)")
        }
        return 1
    }

    private static func makePreviewSeeds(
        requestID: UUID,
        previewID: UUID,
        skipped: CareSkippedEntry
    ) throws -> [[UInt8]] {
        let entry1 = try CleanupPreviewEntry(
            path: "~/Library/Caches/com.example.tool/cache.bin",
            sizeBytes: 4_194_304,
            category: .userCaches
        )
        let entry2 = try CleanupPreviewEntry(
            path: "~/Library/Logs/ExampleApp/run.log",
            sizeBytes: 262_144,
            category: .userLogs
        )
        let cleanupPreview = try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: [entry1, entry2],
            skippedEntries: [skipped],
            totalBytes: entry1.sizeBytes + entry2.sizeBytes,
            omittedEntryCount: 3,
            omittedSkippedCount: 1,
            didHitTimeLimit: false
        )
        let uninstallPreview = try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            bundleSizeBytes: 215_000_000,
            preservedData: [.documents, .containers, .caches]
        )
        return try [
            ControlMessage.carePreview(.cleanup(cleanupPreview)).encode(),
            ControlMessage.carePreview(.uninstall(uninstallPreview)).encode()
        ].map(Array.init)
    }

    private static func makeAppListSeeds(requestID: UUID) throws -> [[UInt8]] {
        let appList = try CareAppList(
            requestID: requestID,
            apps: [
                InstalledAppDescriptor(
                    name: "Sketch",
                    bundleID: "com.bohemiancoding.sketch3",
                    bundlePath: "/Applications/Sketch.app",
                    sizeBytes: 215_000_000,
                    denialReason: nil
                ),
                InstalledAppDescriptor(
                    name: "Safari",
                    bundleID: "com.apple.Safari",
                    bundlePath: "/System/Applications/Safari.app",
                    sizeBytes: 42_000_000,
                    denialReason: .systemProtected
                )
            ],
            omittedAppCount: 0,
            didHitTimeLimit: false
        )
        return try [ControlMessage.careAppList(appList).encode()].map(Array.init)
    }

    private static func makeControlSeeds(
        requestID: UUID,
        previewID: UUID,
        skipped: CareSkippedEntry
    ) throws -> [[UInt8]] {
        let result = try CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: .cleanupConfirm,
            status: .partial,
            removedCount: 2,
            freedBytes: 4_456_448,
            skippedEntries: [skipped],
            omittedSkippedCount: 0
        )
        return try [
            ControlMessage.listCareApps(requestID: requestID).encode(),
            ControlMessage.requestCarePreview(requestID: requestID, target: .cleanup).encode(),
            ControlMessage.requestCarePreview(
                requestID: requestID,
                target: .uninstall(bundlePath: "/Applications/Sketch.app")
            ).encode(),
            ControlMessage.confirmCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup).encode(),
            ControlMessage.confirmCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall).encode(),
            ControlMessage.cancelCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup).encode(),
            ControlMessage.cancelCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall).encode(),
            ControlMessage.careActionResult(result).encode()
        ].map(Array.init)
    }
}
