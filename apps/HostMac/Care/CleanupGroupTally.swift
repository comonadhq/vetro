import CoreProtocol
import Foundation

struct CleanupChosenGroup: Equatable, Sendable {
    let kind: CleanupGroupKind
    let targets: [CleanupTarget]
}

enum CleanupStep: Equatable, Sendable {
    case freed(bytes: UInt64)
    case ended(CleanupTarget, CleanupItemEnd)
}

struct CleanupGroupTally {
    let kind: CleanupGroupKind
    private let itemCount: Int
    private(set) var removed: [String] = []
    private(set) var removedBytes: UInt64 = 0
    private(set) var doneItems: UInt32 = 0
    private(set) var wasInterrupted = false
    private var goneCount = 0
    private var openItemBytes: UInt64 = 0
    private var moves: [CareAuditMove] = []
    private var kept: [CareSkippedEntry] = []
    private var denials: [CareAuditDenial] = []

    init(_ group: CleanupChosenGroup) {
        kind = group.kind
        itemCount = group.targets.count
    }

    var freedBytes: UInt64 {
        kind.ending == .deleted ? removedBytes.saturatingAdd(openItemBytes) : 0
    }

    private var untouchedCount: Int {
        max(0, itemCount - removed.count - kept.count - goneCount)
    }

    mutating func note(_ step: CleanupStep) {
        switch step {
        case let .freed(bytes):
            openItemBytes = bytes
        case let .ended(target, end):
            openItemBytes = 0
            close(target, end)
        }
    }

    func result(maxKeptBytes: Int = 6000) -> CleanupGroupResult? {
        var bytesLeft = maxKeptBytes
        let listed = kept.prefix(CleanupWireLimits.maxKeptPerGroup).prefix { entry in
            bytesLeft -= entry.path.utf8.count + 3
            return bytesLeft >= 0
        }
        return try? CleanupGroupResult(
            kind: kind,
            removedCount: UInt32(removed.count),
            removedBytes: removedBytes,
            kept: Array(listed),
            unlistedKeptCount: UInt32(kept.count - listed.count + untouchedCount)
        )
    }

    func auditSummary(from started: CareAuditSummary) -> CareAuditSummary {
        CareAuditSummary(
            requestID: started.requestID,
            previewID: started.previewID,
            action: started.action,
            paths: removed,
            denials: denials,
            moves: moves,
            result: denials.isEmpty ? .done : .partial,
            removedCount: UInt32(removed.count),
            freedBytes: freedBytes
        )
    }

    private mutating func close(_ target: CleanupTarget, _ end: CleanupItemEnd) {
        switch end {
        case let .removed(bytes, trashName):
            doneItems += 1
            removed.append(target.displayPath)
            if let trashName {
                moves.append(CareAuditMove(path: target.displayPath, trashName: trashName))
            }
            removedBytes = removedBytes.saturatingAdd(bytes)
        case .gone:
            doneItems += 1
            goneCount += 1
            deny(target, reason: .disappeared)
        case let .kept(reason, bytes, recoveryPaths):
            doneItems += 1
            removedBytes = removedBytes.saturatingAdd(bytes)
            keep(target, reason: reason, recoveryPaths: recoveryPaths)
        case let .interrupted(bytes, recoveryPaths):
            wasInterrupted = true
            removedBytes = removedBytes.saturatingAdd(bytes)
            keep(target, reason: .interrupted, recoveryPaths: recoveryPaths)
        }
    }

    private mutating func keep(_ target: CleanupTarget, reason: CareDenialReason, recoveryPaths: [String]) {
        if let entry = try? CareSkippedEntry(path: target.displayPath, reason: reason) {
            kept.append(entry)
        }
        deny(target, reason: reason)
        denials += recoveryPaths.map { CareAuditDenial(path: $0, reason: "rollback_recovered") }
    }

    private mutating func deny(_ target: CleanupTarget, reason: CareDenialReason) {
        denials.append(CareAuditDenial(
            path: target.displayPath,
            reason: CareAuditFormatter.denialReasonLabel(reason)
        ))
    }
}
