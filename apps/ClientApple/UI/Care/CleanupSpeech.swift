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
        case let .cleaning(progress):
            return CleanupCopy.bytes(progress?.removedBytes ?? 0)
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
        if result.freedBytes > 0 {
            let now = CleanupCopy.bytes(result.diskAfter.availableBytes)
            let before = CleanupCopy.bytes(result.diskBefore.availableBytes)
            notes.append(String(localized: "The Mac has \(now) free now. Before, it had \(before)."))
            if result.isSpaceLate {
                notes.append(String(localized: "macOS can take some time to free all of this space."))
            }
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
        groups.filter { $0.kind.ending == .deleted }.reduce(0) { $0 &+ $1.removedBytes }
    }

    var movedBytes: UInt64 {
        groups.filter { $0.kind.ending == .movedToTrash }.reduce(0) { $0 &+ $1.removedBytes }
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
