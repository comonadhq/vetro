import CoreProtocol
import Foundation

struct HostCleanupPreviewOutcome: Equatable, Sendable {
    let payload: CleanupPreviewPayload
    let preview: CarePreview
}

struct HostCleanupConfirmOutcome: Equatable, Sendable {
    let result: CareActionResult
    let removedPaths: [String]
    let denials: [CareAuditDenial]
}

struct HostCleanup: Sendable {
    static let defaultWalkTimeLimit: Duration = .seconds(5)

    let homeDirectoryPath: String
    let auditLogDirectoryPath: String
    let files: any CareFilePort
    let walkTimeLimit: Duration
    let now: @Sendable () -> ContinuousClock.Instant

    init(
        homeDirectoryPath: String,
        auditLogDirectoryPath: String,
        files: any CareFilePort,
        walkTimeLimit: Duration = HostCleanup.defaultWalkTimeLimit,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.homeDirectoryPath = CareFiles.canonicalRealPath(homeDirectoryPath)
        self.auditLogDirectoryPath = CareFiles.canonicalRealPath(auditLogDirectoryPath)
        self.files = files
        self.walkTimeLimit = walkTimeLimit
        self.now = now
    }

    func buildPreview(requestID: UUID, sessionID: UUID) -> HostCleanupPreviewOutcome {
        let deadline = now() + walkTimeLimit
        var state = CleanupWalkState()

        let roots: [String] = [
            CarePathNormalizer.join(homeDirectoryPath, "Library/Caches"),
            CarePathNormalizer.join(homeDirectoryPath, "Library/Logs")
        ]

        for rootPath in roots {
            if now() >= deadline {
                state.didHitTimeLimit = true
                break
            }
            if walkRoot(rootPath: rootPath, deadline: deadline, state: &state) {
                state.didHitTimeLimit = true
                break
            }
        }

        state.discovered.sort { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.displayPath < rhs.displayPath
        }
        state.skipped.sort { $0.path < $1.path }

        let previewID = UUID()
        let packed = packPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            state: state
        )
        let preview = CarePreview(
            previewID: previewID,
            sessionID: sessionID,
            kind: .cleanup(packed.includedTargets)
        )
        return HostCleanupPreviewOutcome(payload: packed.payload, preview: preview)
    }

    func confirm(
        targets: [CareCleanupTargetItem],
        requestID: UUID,
        previewID: UUID,
        authorizeMutation: @Sendable (() -> Result<Void, CareFileMutationError>)
            -> Result<Void, CareFileMutationError>? = { $0() }
    ) -> HostCleanupConfirmOutcome {
        var tracker = CleanupConfirmTracker()
        var revoked = false

        for target in targets {
            if revoked {
                tracker.recordSkip(path: target.displayPath, reason: .permissionDenied)
                continue
            }
            if !confirmSingleTarget(target, tracker: &tracker, authorizeMutation: authorizeMutation) {
                revoked = true
            }
        }

        let status: CareActionStatus = if revoked, tracker.removedCount == 0 {
            .refusedViewOnly
        } else {
            tracker.skipped.isEmpty ? .done : .partial
        }
        let result = packActionResult(
            requestID: requestID,
            previewID: previewID,
            status: status,
            tracker: tracker
        )
        return HostCleanupConfirmOutcome(
            result: result,
            removedPaths: tracker.removedPaths,
            denials: tracker.denials
        )
    }
}

private struct CleanupWalkState {
    var discovered: [CareCleanupTargetItem] = []
    var skipped: [CareSkippedEntry] = []
    var didHitTimeLimit = false

    mutating func appendSkipped(path: String, reason: CareDenialReason) {
        if let entry = try? CareSkippedEntry(path: path, reason: reason) {
            skipped.append(entry)
        }
    }
}

private struct CleanupConfirmTracker {
    var removedCount: UInt32 = 0
    var freedBytes: UInt64 = 0
    var removedPaths: [String] = []
    var skipped: [CareSkippedEntry] = []
    var denials: [CareAuditDenial] = []

    mutating func recordRemoved(path: String, bytes: UInt64) {
        removedCount &+= 1
        let (sum, overflow) = freedBytes.addingReportingOverflow(bytes)
        freedBytes = overflow ? UInt64.max : sum
        removedPaths.append(path)
    }

    mutating func recordSkip(path: String, reason: CareDenialReason) {
        if let entry = try? CareSkippedEntry(path: path, reason: reason) {
            skipped.append(entry)
        }
        denials.append(CareAuditDenial(path: path, reason: CareAuditFormatter.denialReasonLabel(reason)))
    }
}

private extension HostCleanup {
    func confirmSingleTarget(
        _ target: CareCleanupTargetItem,
        tracker: inout CleanupConfirmTracker,
        authorizeMutation: @Sendable (() -> Result<Void, CareFileMutationError>) -> Result<Void, CareFileMutationError>?
    ) -> Bool {
        let rootPath = rootPath(for: target.category)
        switch files.attributes(at: target.canonicalPath, withinRoot: rootPath) {
        case let .failure(reason):
            tracker.recordSkip(path: target.displayPath, reason: reason)
            return true
        case let .success(attrs):
            let candidate = makeCleanupCandidate(from: attrs)
            switch careVerdict(.cleanup(candidate)) {
            case let .deny(reason):
                tracker.recordSkip(path: target.displayPath, reason: reason)
                return true
            case .allow(.removeCleanupFile):
                guard let removeResult = authorizeMutation({
                    files.remove(
                        at: target.canonicalPath,
                        withinRoot: rootPath,
                        expectedIdentity: target.identity
                    )
                }) else {
                    tracker.recordSkip(path: target.displayPath, reason: .permissionDenied)
                    return false
                }
                switch removeResult {
                case .success:
                    tracker.recordRemoved(path: target.displayPath, bytes: attrs.sizeBytes)
                case let .failure(error):
                    tracker.recordSkip(path: target.displayPath, reason: error.reason)
                    if let recoveryPath = error.recoveryPath {
                        let recoveryDisplay = CarePathNormalizer.displayPath(
                            for: recoveryPath,
                            homeDirectoryPath: homeDirectoryPath
                        )
                        tracker.denials.append(CareAuditDenial(path: recoveryDisplay, reason: "rollback_recovered"))
                    }
                }
                return true
            case .allow(.trashAppBundle):
                tracker.recordSkip(path: target.displayPath, reason: .outsideAllowlist)
                return true
            }
        }
    }

    func walkRoot(
        rootPath: String,
        deadline: ContinuousClock.Instant,
        state: inout CleanupWalkState
    ) -> Bool {
        let rootDisplay = CarePathNormalizer.displayPath(for: rootPath, homeDirectoryPath: homeDirectoryPath)
        switch files.attributes(at: rootPath, withinRoot: homeDirectoryPath) {
        case .failure(.disappeared):
            return false
        case let .failure(reason):
            state.appendSkipped(path: rootDisplay, reason: reason)
            return false
        case let .success(rootAttrs):
            if rootAttrs.isSymlink || rootAttrs.hasSymlinkAncestor {
                state.appendSkipped(path: rootDisplay, reason: .symlink)
                return false
            }
            guard rootAttrs.isDirectory else {
                return false
            }
        }

        var stack: [String] = [rootPath]
        while let currentDir = stack.popLast() {
            if now() >= deadline {
                return true
            }
            let enumResult = files.forEachDirectoryEntry(at: currentDir, deadline: deadline, now: now) { childName in
                let childPath = CarePathNormalizer.join(currentDir, childName)
                let display = CarePathNormalizer.displayPath(for: childPath, homeDirectoryPath: homeDirectoryPath)
                if CarePolicy.isAppleOwnedRelativeComponent(childName) {
                    state.appendSkipped(path: display, reason: .appleOwnedPath)
                    return
                }
                processChild(
                    childPath: childPath,
                    displayPath: display,
                    rootPath: rootPath,
                    stack: &stack,
                    state: &state
                )
            }
            switch enumResult {
            case .success(true):
                return true
            case .success(false):
                break
            case let .failure(reason):
                let display = CarePathNormalizer.displayPath(for: currentDir, homeDirectoryPath: homeDirectoryPath)
                state.appendSkipped(path: display, reason: reason)
            }
        }
        return false
    }

    func processChild(
        childPath: String,
        displayPath: String,
        rootPath: String,
        stack: inout [String],
        state: inout CleanupWalkState
    ) {
        switch files.attributes(at: childPath, withinRoot: rootPath) {
        case .failure(.disappeared):
            return
        case let .failure(reason):
            state.appendSkipped(path: displayPath, reason: reason)
        case let .success(attrs):
            if attrs.isSymlink || attrs.hasSymlinkAncestor {
                state.appendSkipped(path: displayPath, reason: .symlink)
                return
            }
            if attrs.isDirectory {
                if attrs.isRestricted {
                    state.appendSkipped(path: displayPath, reason: .systemProtected)
                } else {
                    stack.append(childPath)
                }
                return
            }
            let candidate = makeCleanupCandidate(from: attrs)
            switch careVerdict(.cleanup(candidate)) {
            case let .allow(.removeCleanupFile(category)):
                state.discovered.append(CareCleanupTargetItem(
                    displayPath: displayPath,
                    canonicalPath: childPath,
                    identity: attrs.identity,
                    sizeBytes: attrs.sizeBytes,
                    category: category
                ))
            case let .deny(reason):
                state.appendSkipped(path: displayPath, reason: reason)
            case .allow(.trashAppBundle):
                state.appendSkipped(path: displayPath, reason: .outsideAllowlist)
            }
        }
    }

    func packPreviewPayload(
        requestID: UUID,
        previewID: UUID,
        state: CleanupWalkState
    ) -> (payload: CleanupPreviewPayload, includedTargets: [CareCleanupTargetItem]) {
        var usedBytes = 64
        var includedTargets: [CareCleanupTargetItem] = []
        var includedEntries: [CleanupPreviewEntry] = []
        var totalBytes: UInt64 = 0
        var omittedEntryCount: UInt32 = 0

        for item in state.discovered {
            guard includedEntries.count < CareWireLimits.maxPreviewEntries,
                  let wireEntry = try? CleanupPreviewEntry(
                      path: item.displayPath,
                      sizeBytes: item.sizeBytes,
                      category: item.category
                  )
            else {
                omittedEntryCount &+= 1
                continue
            }
            let entryBytes = 2 + item.displayPath.utf8.count + 8 + 1
            let (nextTotal, overflow) = totalBytes.addingReportingOverflow(item.sizeBytes)
            if usedBytes + entryBytes > CareWireLimits.maxPayloadBytes || overflow {
                omittedEntryCount &+= 1
                continue
            }
            usedBytes += entryBytes
            totalBytes = nextTotal
            includedTargets.append(item)
            includedEntries.append(wireEntry)
        }

        var includedSkipped: [CareSkippedEntry] = []
        var omittedSkippedCount: UInt32 = 0
        for item in state.skipped {
            let itemBytes = 2 + item.path.utf8.count + 1
            if includedSkipped.count >= CareWireLimits.maxSkippedEntries
                || usedBytes + itemBytes > CareWireLimits.maxPayloadBytes {
                omittedSkippedCount &+= 1
                continue
            }
            usedBytes += itemBytes
            includedSkipped.append(item)
        }

        let payload = (try? CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: includedEntries,
            skippedEntries: includedSkipped,
            totalBytes: totalBytes,
            omittedEntryCount: omittedEntryCount,
            omittedSkippedCount: omittedSkippedCount,
            didHitTimeLimit: state.didHitTimeLimit
        )) ?? makeEmptyPreview(requestID: requestID, previewID: previewID, didHitTimeLimit: state.didHitTimeLimit)
        return (payload, includedTargets)
    }

    func packActionResult(
        requestID: UUID,
        previewID: UUID,
        status: CareActionStatus,
        tracker: CleanupConfirmTracker
    ) -> CareActionResult {
        var usedBytes = 64
        var includedSkipped: [CareSkippedEntry] = []
        var omittedSkippedCount: UInt32 = 0
        for item in tracker.skipped {
            let itemBytes = 2 + item.path.utf8.count + 1
            if includedSkipped.count >= CareWireLimits.maxSkippedEntries
                || usedBytes + itemBytes > CareWireLimits.maxPayloadBytes {
                omittedSkippedCount &+= 1
                continue
            }
            usedBytes += itemBytes
            includedSkipped.append(item)
        }
        return (try? CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: .cleanupConfirm,
            status: status,
            removedCount: tracker.removedCount,
            freedBytes: tracker.freedBytes,
            skippedEntries: includedSkipped,
            omittedSkippedCount: omittedSkippedCount
        )) ?? makeEmptyResult(requestID: requestID, previewID: previewID, status: .failed)
    }

    func makeCleanupCandidate(from attrs: CareFileAttributes) -> CleanupCandidate {
        CleanupCandidate(
            homeDirectoryPath: homeDirectoryPath,
            candidatePath: attrs.candidatePath,
            resolvedPath: attrs.resolvedPath,
            auditLogDirectoryPath: auditLogDirectoryPath,
            isRegularFile: attrs.isRegularFile,
            isSymlink: attrs.isSymlink,
            hasSymlinkAncestor: attrs.hasSymlinkAncestor,
            isRestricted: attrs.isRestricted,
            isReadableAndWritable: attrs.isReadableAndWritable
        )
    }

    func rootPath(for category: CareCleanupCategory) -> String {
        switch category {
        case .userCaches:
            CarePathNormalizer.join(homeDirectoryPath, "Library/Caches")
        case .userLogs:
            CarePathNormalizer.join(homeDirectoryPath, "Library/Logs")
        }
    }

    func makeEmptyPreview(
        requestID: UUID,
        previewID: UUID,
        didHitTimeLimit: Bool
    ) -> CleanupPreviewPayload {
        do {
            return try CleanupPreviewPayload(
                requestID: requestID,
                previewID: previewID,
                entries: [],
                skippedEntries: [],
                totalBytes: 0,
                omittedEntryCount: 0,
                omittedSkippedCount: 0,
                didHitTimeLimit: didHitTimeLimit
            )
        } catch {
            preconditionFailure("Empty CleanupPreviewPayload failed validation: \(error)")
        }
    }

    func makeEmptyResult(
        requestID: UUID,
        previewID: UUID,
        status: CareActionStatus
    ) -> CareActionResult {
        do {
            return try CareActionResult(
                requestID: requestID,
                previewID: previewID,
                action: .cleanupConfirm,
                status: status
            )
        } catch {
            preconditionFailure("Empty CareActionResult failed validation: \(error)")
        }
    }
}
