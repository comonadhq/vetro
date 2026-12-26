import CoreProtocol
import Foundation
@testable import VetroHost

protocol ForwardingCareFiles: CareFilePort {
    var files: CareFiles { get }
}

extension ForwardingCareFiles {
    func forEachDirectoryEntry(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        files.forEachDirectoryEntry(at: path, deadline: deadline, now: now, visit: visit)
    }

    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        files.size(at: path, deadline: deadline, now: now)
    }

    func readAppBundleMetadata(
        at bundlePath: String,
        deadline: ContinuousClock.Instant?,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareAppBundleMetadata {
        files.readAppBundleMetadata(at: bundlePath, deadline: deadline, now: now)
    }

    func forEachLargeFile(
        below rootPath: String,
        atLeast minimumBytes: UInt64,
        within limit: CareWalkLimit,
        enter: ([String]) -> Bool,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        files.forEachLargeFile(below: rootPath, atLeast: minimumBytes, within: limit, enter: enter, visit: visit)
    }

    func removeTree(
        at path: String,
        withinRoot rootPath: String,
        expectedIdentity: CareFileIdentity,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> CareTreeRemoval {
        files.removeTree(
            at: path,
            withinRoot: rootPath,
            expectedIdentity: expectedIdentity,
            inStep: inStep,
            freed: freed
        )
    }

    func trash(
        at path: String,
        expectedIdentity: CareFileIdentity?,
        withinRoot rootPath: String?,
        expectedRootIdentity: CareFileIdentity?,
        item: CareTrashItem
    ) -> Result<URL, CareFileMutationError> {
        files.trash(
            at: path,
            expectedIdentity: expectedIdentity,
            withinRoot: rootPath,
            expectedRootIdentity: expectedRootIdentity,
            item: item
        )
    }
}
