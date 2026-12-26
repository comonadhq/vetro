import AppKit
import CoreProtocol
import Foundation

struct CareFileIdentity: Equatable, Hashable, Sendable {
    let device: UInt64
    let inode: UInt64
}

struct CareFileMutationError: Error, Equatable, Sendable {
    let reason: CareDenialReason
    let recoveryPath: String?

    init(_ reason: CareDenialReason, recoveryPath: String? = nil) {
        self.reason = reason
        self.recoveryPath = recoveryPath
    }

    var recoveryPaths: [String] {
        recoveryPath.map { [$0] } ?? []
    }
}

struct CareFileAttributes: Equatable, Sendable {
    let candidatePath: String
    let resolvedPath: String
    let identity: CareFileIdentity
    let sizeBytes: UInt64
    let isRegularFile: Bool
    let isDirectory: Bool
    let isSymlink: Bool
    let hasSymlinkAncestor: Bool
    let isRestricted: Bool
    let isWritable: Bool
    let isParentWritable: Bool
    let isOnlyInCloud: Bool
    let changedAt: Date
}

struct CareAppBundleMetadata: Equatable, Sendable {
    let name: String
    let bundleID: String?
    let isValidAppBundle: Bool
    let didHitTimeLimit: Bool

    init(
        name: String,
        bundleID: String?,
        isValidAppBundle: Bool,
        didHitTimeLimit: Bool = false
    ) {
        self.name = name
        self.bundleID = bundleID
        self.isValidAppBundle = isValidAppBundle
        self.didHitTimeLimit = didHitTimeLimit
    }
}

struct CareDirectorySizeResult: Equatable, Sendable {
    let bytes: UInt64
    let allocatedBytes: UInt64
    let newestChange: Date
    let holdsProgram: Bool
    let didHitTimeLimit: Bool
    let hadReadError: Bool

    init(
        bytes: UInt64,
        allocatedBytes: UInt64 = 0,
        newestChange: Date = .distantPast,
        holdsProgram: Bool = false,
        didHitTimeLimit: Bool,
        hadReadError: Bool = false
    ) {
        self.bytes = bytes
        self.allocatedBytes = allocatedBytes
        self.newestChange = newestChange
        self.holdsProgram = holdsProgram
        self.didHitTimeLimit = didHitTimeLimit
        self.hadReadError = hadReadError
    }

    var partialReason: CarePartialSizeReason? {
        switch (didHitTimeLimit, hadReadError) {
        case (true, true): .timeLimitAndUnreadableEntries
        case (true, false): .timeLimit
        case (false, true): .unreadableEntries
        case (false, false): nil
        }
    }
}

protocol RunningApplicationsPort: Sendable {
    func isBundleRunning(bundleID: String?, bundlePath: String) -> Bool
}

struct WorkspaceRunningApplicationsPort: RunningApplicationsPort {
    func isBundleRunning(bundleID: String?, bundlePath: String) -> Bool {
        let normalizedTarget = CareFiles.canonicalRealPath(bundlePath)
        let lowerBundleID = bundleID?.lowercased()
        for app in NSWorkspace.shared.runningApplications {
            if let lowerBundleID, let runningID = app.bundleIdentifier?.lowercased(), runningID == lowerBundleID {
                return true
            }
            if let runningURL = app.bundleURL {
                let runningPath = CareFiles.canonicalRealPath(runningURL.path)
                if runningPath.lowercased() == normalizedTarget.lowercased() {
                    return true
                }
            }
        }
        return false
    }
}

struct StubRunningApplicationsPort: RunningApplicationsPort {
    let runningBundleIDs: Set<String>
    let runningBundlePaths: Set<String>

    init(runningBundleIDs: Set<String> = [], runningBundlePaths: Set<String> = []) {
        self.runningBundleIDs = Set(runningBundleIDs.map { $0.lowercased() })
        self.runningBundlePaths = Set(runningBundlePaths.map { $0.lowercased() })
    }

    func isBundleRunning(bundleID: String?, bundlePath: String) -> Bool {
        if let bundleID, runningBundleIDs.contains(bundleID.lowercased()) {
            return true
        }
        return runningBundlePaths.contains(bundlePath.lowercased())
    }
}

protocol CareFilePort: Sendable {
    func forEachDirectoryEntry(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason>
    func attributes(at path: String, withinRoot rootPath: String?) -> Result<CareFileAttributes, CareDenialReason>
    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult
    func readAppBundleMetadata(
        at bundlePath: String,
        deadline: ContinuousClock.Instant?,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareAppBundleMetadata
    func forEachLargeFile(
        below rootPath: String,
        atLeast minimumBytes: UInt64,
        within limit: CareWalkLimit,
        enter: ([String]) -> Bool,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason>
    func removeTree(
        at path: String,
        withinRoot rootPath: String,
        expectedIdentity: CareFileIdentity,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> CareTreeRemoval
    func trash(
        at path: String,
        expectedIdentity: CareFileIdentity?,
        withinRoot rootPath: String?,
        expectedRootIdentity: CareFileIdentity?,
        item: CareTrashItem
    ) -> Result<URL, CareFileMutationError>
}

struct CareWalkLimit {
    let deadline: ContinuousClock.Instant
    let now: () -> ContinuousClock.Instant
}

enum CareTrashItem: Equatable, Sendable {
    case appBundle(bundleID: String?)
    case cleanupItem
}

extension CareFilePort {
    func readAppBundleMetadata(at bundlePath: String) -> CareAppBundleMetadata {
        readAppBundleMetadata(at: bundlePath, deadline: nil, now: { ContinuousClock.now })
    }

    func trash(
        at path: String,
        expectedIdentity: CareFileIdentity?,
        withinRoot rootPath: String?,
        expectedRootIdentity: CareFileIdentity?
    ) -> Result<URL, CareFileMutationError> {
        trash(
            at: path,
            expectedIdentity: expectedIdentity,
            withinRoot: rootPath,
            expectedRootIdentity: expectedRootIdentity,
            item: .appBundle(bundleID: nil)
        )
    }
}

struct InertCareFilePort: CareFilePort {
    func forEachDirectoryEntry(
        at _: String,
        deadline _: ContinuousClock.Instant,
        now _: @Sendable () -> ContinuousClock.Instant,
        visit _: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        .success(false)
    }

    func attributes(at _: String, withinRoot _: String?) -> Result<CareFileAttributes, CareDenialReason> {
        .failure(.disappeared)
    }

    func size(
        at _: String,
        deadline _: ContinuousClock.Instant,
        now _: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false)
    }

    func readAppBundleMetadata(
        at bundlePath: String,
        deadline _: ContinuousClock.Instant?,
        now _: @Sendable () -> ContinuousClock.Instant
    ) -> CareAppBundleMetadata {
        CareAppBundleMetadata(
            name: URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent,
            bundleID: nil,
            isValidAppBundle: false
        )
    }

    func forEachLargeFile(
        below _: String,
        atLeast _: UInt64,
        within _: CareWalkLimit,
        enter _: ([String]) -> Bool,
        visit _: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        .success(false)
    }

    func removeTree(
        at _: String,
        withinRoot _: String,
        expectedIdentity _: CareFileIdentity,
        inStep _: CareStepGate,
        freed _: (UInt64) -> Void
    ) -> CareTreeRemoval {
        CareTreeRemoval(refusal: .permissionDenied)
    }

    func trash(
        at _: String,
        expectedIdentity _: CareFileIdentity?,
        withinRoot _: String?,
        expectedRootIdentity _: CareFileIdentity?,
        item _: CareTrashItem
    ) -> Result<URL, CareFileMutationError> {
        .failure(CareFileMutationError(.permissionDenied))
    }
}
