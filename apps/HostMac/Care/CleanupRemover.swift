import CoreProtocol
import Foundation

enum CleanupItemEnd: Equatable, Sendable {
    case removed(bytes: UInt64, trashName: String? = nil)
    case gone
    case kept(CareDenialReason, removedBytes: UInt64 = 0, recoveryPaths: [String] = [])
    case interrupted(removedBytes: UInt64 = 0, recoveryPaths: [String] = [])
}

struct CleanupRemover: Sendable {
    static let reportInterval = Duration.milliseconds(250)

    let scanner: CleanupScanner
    var shouldStop: @Sendable () -> Bool = { false }

    func steps(
        for group: CleanupChosenGroup,
        inStep: @escaping @Sendable (() -> Void) -> Bool
    ) -> AsyncStream<CleanupStep> {
        CareWorker.steps { report in
            var lastReport = scanner.now()
            for target in group.targets {
                let end = remove(target, inStep: inStep) { bytes in
                    if scanner.now() - lastReport >= Self.reportInterval {
                        lastReport = scanner.now()
                        report(.freed(bytes: bytes))
                    }
                }
                report(.ended(target, end))
                if case .interrupted = end {
                    return
                }
            }
        }
    }

    func remove(
        _ target: CleanupTarget,
        inStep: CareStepGate,
        freed: (UInt64) -> Void = { _ in }
    ) -> CleanupItemEnd {
        let attributes: CareFileAttributes
        switch scanner.files.attributes(at: target.path, withinRoot: target.rootPath) {
        case let .success(read): attributes = read
        case .failure(.disappeared): return .gone
        case let .failure(reason): return .kept(reason)
        }
        let action: CareAllowedAction
        switch scanner.verdict(kind: target.kind, attributes: attributes, homeDevice: scanner.homeDevice()) {
        case let .allow(allowed): action = allowed
        case let .deny(reason): return .kept(reason)
        }
        let size = measure(target)
        guard !shouldStop() else {
            return .interrupted()
        }
        let refusal = scanner.contentRefusal(kind: target.kind, attributes: attributes, size: size)
            ?? cloudRefusal(of: target)
            ?? scanner.activity().refusal(for: attributes.resolvedPath, kind: target.kind)
            ?? changeRefusal(of: target, contents: size)
        if let refusal {
            return .kept(refusal)
        }
        let bytes = size.allocatedBytes
        switch action {
        case .trashAppBundle:
            return .kept(.outsideAllowlist)
        case .trashCleanupItem:
            return moveToTrash(target, bytes: bytes, inStep: inStep)
        case .deleteCleanupItem:
            return target.simulatorID.map { deleteSimulator($0, bytes: bytes, inStep: inStep) }
                ?? deleteTree(target, inStep: inStep, freed: freed)
        }
    }

    private func deleteTree(
        _ target: CleanupTarget,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> CleanupItemEnd {
        let removal = scanner.files.removeTree(
            at: target.path,
            withinRoot: target.rootPath,
            expectedIdentity: target.identity,
            inStep: inStep,
            freed: freed
        )
        switch removal.refusal {
        case nil:
            return .removed(bytes: removal.removedBytes)
        case .interrupted:
            return .interrupted(removedBytes: removal.removedBytes, recoveryPaths: removal.recoveryPaths)
        case let reason?:
            return .kept(reason, removedBytes: removal.removedBytes, recoveryPaths: removal.recoveryPaths)
        }
    }

    private func moveToTrash(_ target: CleanupTarget, bytes: UInt64, inStep: CareStepGate) -> CleanupItemEnd {
        var moved: Result<URL, CareFileMutationError> = .failure(CareFileMutationError(.interrupted))
        let didRun = inStep {
            moved = scanner.files.trash(
                at: target.path,
                expectedIdentity: target.identity,
                withinRoot: target.rootPath,
                expectedRootIdentity: nil,
                item: .cleanupItem
            )
        }
        guard didRun else {
            return .interrupted()
        }
        switch moved {
        case let .success(place): return .removed(bytes: bytes, trashName: place.lastPathComponent)
        case let .failure(error): return .kept(error.reason, recoveryPaths: error.recoveryPaths)
        }
    }

    private func deleteSimulator(_ id: UUID, bytes: UInt64, inStep: CareStepGate) -> CleanupItemEnd {
        guard scanner.system.simulators()?.first(where: { $0.id == id })?.isShutDown == true else {
            return .kept(.inUse)
        }
        return switch scanner.system.deleteSimulator(id, inStep: inStep) {
        case .deleted: .removed(bytes: bytes)
        case .notAllowed: .interrupted()
        case .failed: .kept(.removalFailed)
        }
    }

    private func changeRefusal(
        of target: CleanupTarget,
        contents size: CareDirectorySizeResult
    ) -> CareDenialReason? {
        guard !target.kind.appsMakeItAgain else {
            return nil
        }
        let attributes: CareFileAttributes
        switch scanner.files.attributes(at: target.path, withinRoot: target.rootPath) {
        case let .success(read): attributes = read
        case let .failure(reason): return reason
        }
        guard attributes.identity == target.identity else {
            return .disappeared
        }
        guard CleanupFingerprint.make(of: attributes) == target.fingerprint else {
            return .inUse
        }
        guard let expected = target.contentsFingerprint, size.partialReason == nil else {
            return target.contentsFingerprint == nil ? nil : .walkTimedOut
        }
        return CleanupFingerprint.make(of: attributes, contents: size) == expected ? nil : .inUse
    }

    private func cloudRefusal(of target: CleanupTarget) -> CareDenialReason? {
        var folders = CleanupSyncedFolders()
        let deadline = scanner.now() + scanner.limits.eachGroup
        return scanner.cloudRefusal(
            for: target.path,
            kind: target.kind,
            folders: &folders,
            deadline: deadline,
            now: scanner.now
        )
    }

    private func measure(_ target: CleanupTarget) -> CareDirectorySizeResult {
        let deadline = scanner.now() + scanner.limits.eachGroup
        return scanner.files.size(at: target.path, deadline: deadline, now: { [now = scanner.now, shouldStop] in
            shouldStop() ? deadline : now()
        })
    }
}
