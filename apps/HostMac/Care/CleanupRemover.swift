import CoreProtocol
import Foundation

enum CleanupItemEnd: Equatable, Sendable {
    case removed(bytes: UInt64)
    case kept(CareDenialReason, removedBytes: UInt64, recoveryPath: String?)
    case interrupted(removedBytes: UInt64, recoveryPath: String?)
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
        case let .failure(reason): return .kept(reason, removedBytes: 0, recoveryPath: nil)
        }
        guard attributes.identity == target.identity else {
            return .kept(.disappeared, removedBytes: 0, recoveryPath: nil)
        }
        let openApps = scanner.system.openAppIdentifiers()
        switch scanner.verdict(kind: target.kind, attributes: attributes, openApps: openApps) {
        case let .deny(reason):
            return .kept(reason, removedBytes: 0, recoveryPath: nil)
        case .allow(.trashAppBundle):
            return .kept(.outsideAllowlist, removedBytes: 0, recoveryPath: nil)
        case .allow(.trashCleanupItem):
            if let end = endByMeasure(of: target, attributes: attributes) {
                return end
            }
            return moveToTrash(target, inStep: inStep)
        case .allow(.deleteCleanupItem):
            if let end = endByMeasure(of: target, attributes: attributes) {
                return end
            }
            return target.simulatorID.map { deleteSimulator($0, target: target, inStep: inStep) }
                ?? deleteTree(target, inStep: inStep, freed: freed)
        }
    }

    private func endByMeasure(of target: CleanupTarget, attributes: CareFileAttributes) -> CleanupItemEnd? {
        guard scanner.limits.quietSeconds(for: target.kind) != nil else {
            return nil
        }
        let size = measure(target)
        guard !shouldStop() else {
            return .interrupted(removedBytes: 0, recoveryPath: nil)
        }
        return scanner.quietRefusal(kind: target.kind, attributes: attributes, size: size)
            .map { .kept($0, removedBytes: 0, recoveryPath: nil) }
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
            return .interrupted(removedBytes: removal.removedBytes, recoveryPath: removal.recoveryPath)
        case let reason?:
            return .kept(reason, removedBytes: removal.removedBytes, recoveryPath: removal.recoveryPath)
        }
    }

    private func moveToTrash(_ target: CleanupTarget, inStep: CareStepGate) -> CleanupItemEnd {
        let size = measure(target).allocatedBytes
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
            return .interrupted(removedBytes: 0, recoveryPath: nil)
        }
        switch moved {
        case .success: return .removed(bytes: size)
        case let .failure(error): return .kept(error.reason, removedBytes: 0, recoveryPath: error.recoveryPath)
        }
    }

    private func deleteSimulator(_ id: UUID, target: CleanupTarget, inStep: CareStepGate) -> CleanupItemEnd {
        let size = measure(target).allocatedBytes
        guard scanner.system.simulators()?.first(where: { $0.id == id })?.isShutDown == true else {
            return .kept(.inUse, removedBytes: 0, recoveryPath: nil)
        }
        return switch scanner.system.deleteSimulator(id, inStep: inStep) {
        case .deleted: .removed(bytes: size)
        case .notAllowed: .interrupted(removedBytes: 0, recoveryPath: nil)
        case .failed: .kept(.removalFailed, removedBytes: 0, recoveryPath: nil)
        }
    }

    private func measure(_ target: CleanupTarget) -> CareDirectorySizeResult {
        let deadline = scanner.now() + scanner.limits.eachGroup
        return scanner.files.size(at: target.path, deadline: deadline, now: { [now = scanner.now, shouldStop] in
            shouldStop() ? deadline : now()
        })
    }
}
