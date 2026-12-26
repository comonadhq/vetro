import CoreProtocol
import Foundation

enum CleanupSpeech {
    static let usefulDifference: UInt64 = 100_000_000

    static func caption(for model: CleanupModel) -> LocalizedStringResource {
        switch model.phase {
        case .idle, .scanning: "Scanning…"
        case .ready: "Space to Free"
        case .tooOld: "This scan is too old."
        case .cleaning: "Space Freed"
        case let .finished(result): result.movedOnly ? "Moved to the Trash" : "Space Freed"
        case let .failed(problem): CleanupCopy.problem(problem)
        }
    }

    static func value(for model: CleanupModel) -> String? {
        switch model.phase {
        case .idle, .failed:
            return nil
        case .scanning where model.groups.isEmpty:
            return nil
        case .scanning, .ready, .tooOld:
            if model.foundNothing {
                return String(localized: "Nothing to Clear")
            }
            guard model.hasChoice || model.phase == .scanning || !model.hasItems else {
                return String(localized: "Nothing Selected")
            }
            let freed = model.freedSize.bytes
            return freed == 0 ? CleanupCopy.bytes(0) : String(localized: "About \(CleanupCopy.bytes(freed))")
        case .cleaning:
            return CleanupCopy.bytes(model.cleanedSize.bytes)
        case let .finished(result):
            return CleanupCopy.bytes(result.movedOnly ? result.movedBytes : result.freedBytes)
        }
    }

    static func notes(for model: CleanupModel) -> [String] {
        guard case let .finished(result) = model.phase else {
            return []
        }
        var notes: [String] = []
        if result.end == .stoppedByPerson {
            notes.append(String(localized: "You stopped. The other items stay on the Mac."))
        }
        if result.end == .lostControl {
            notes.append(String(localized: ControlRefusal.text))
        }
        if result.end == .auditFailed {
            notes.append(String(localized: "The Mac could not finish this. Try again."))
        }
        return notes
    }

    static func announcement(for phase: CleanupModel.Phase, model: CleanupModel) -> String? {
        switch phase {
        case .idle, .scanning, .cleaning:
            return nil
        case .ready, .finished, .tooOld, .failed:
            var parts = [String(localized: caption(for: model)), value(for: model)].compactMap(\.self)
            if case let .finished(result) = phase, result.keptCount > 0 {
                parts.append(String(localized: "\(result.keptCount) items stay on the Mac."))
            }
            return parts.formatted(.list(type: .and, width: .narrow))
        }
    }
}

extension CleanupResult {
    var freedBytes: UInt64 {
        shownBytes { $0.ending == .deleted }
    }

    var movedBytes: UInt64 {
        shownBytes { $0.ending == .movedToTrash }
    }

    var freeSpace: LocalizedStringResource? {
        guard freedBytes > 0 else {
            return nil
        }
        let now = CleanupCopy.bytes(diskAfter.availableBytes)
        let before = CleanupCopy.bytes(diskBefore.availableBytes)
        return now == before
            ? "\(now) free of \(CleanupCopy.bytes(diskAfter.totalBytes))"
            : "The Mac has \(now) free now. Before, it had \(before)."
    }

    private func shownBytes(where isWanted: (CleanupGroupKind) -> Bool) -> UInt64 {
        groups.filter { isWanted($0.kind) }
            .reduce(CleanupSize()) { $0 + CleanupSize(bytes: $1.removedBytes).shown }
            .shown.bytes
    }

    var movedOnly: Bool {
        !groups.isEmpty && groups.allSatisfy { $0.kind.ending == .movedToTrash }
    }

    var keptCount: Int {
        groups.reduce(0) { $0 + $1.keptCount }
    }

    var isSpaceLate: Bool {
        let grown = diskAfter.availableBytes > diskBefore.availableBytes
            ? diskAfter.availableBytes - diskBefore.availableBytes
            : 0
        guard freedBytes > grown else {
            return false
        }
        let missing = freedBytes - grown
        return missing > CleanupSpeech.usefulDifference && missing > freedBytes / 10
    }
}

extension CleanupModel {
    var isCleaning: Bool {
        if case .cleaning = phase { true } else { false }
    }

    var presentKind: CleanupGroupKind? {
        if case let .cleaning(progress) = phase { progress?.kind } else { nil }
    }

    var isComplete: Bool {
        if case let .finished(result) = phase { result.end == .finished && result.keptCount == 0 } else { false }
    }

    var foundNothing: Bool {
        previewID != nil && !hasItems && kindsLeftOut.isEmpty
    }

    var offersNewScan: Bool {
        switch phase {
        case .ready, .finished: true
        case .idle, .scanning, .tooOld, .cleaning, .failed: false
        }
    }

    var workShare: Double? {
        switch phase {
        case .scanning: arrivedShare
        case let .cleaning(progress): progress.map { Double($0.doneItems) / Double(max(1, $0.totalItems)) } ?? 0
        case .idle, .ready, .tooOld, .finished, .failed: nil
        }
    }
}
