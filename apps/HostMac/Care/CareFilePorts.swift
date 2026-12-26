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

struct RunningApps: Equatable, Sendable {
    private let bundleIDs: Set<String>
    private let foldersWithPrograms: Set<String>?

    init(bundleIDs: some Sequence<String> = [], programPaths: [String]?) {
        self.bundleIDs = Set(bundleIDs.map { $0.lowercased() })
        foldersWithPrograms = programPaths.map { paths in
            paths.reduce(into: []) { folders, path in
                var rest = Substring(path.lowercased())
                while !rest.isEmpty, folders.insert(String(rest)).inserted {
                    rest = rest[..<(rest.lastIndex(of: "/") ?? rest.startIndex)]
                }
            }
        }
    }

    func use(bundleID: String?, at paths: [String]) -> Bool {
        if let bundleID, bundleIDs.contains(bundleID.lowercased()) {
            return true
        }
        return foldersWithPrograms.map { folders in
            paths.contains { folders.contains($0.lowercased()) }
        } ?? true
    }
}

protocol RunningApplicationsPort: Sendable {
    func runningApps() -> RunningApps
}

struct WorkspaceRunningApplicationsPort: RunningApplicationsPort {
    func runningApps() -> RunningApps {
        RunningApps(
            bundleIDs: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier),
            programPaths: RunningProcesses.programPaths()?.map(CareFiles.canonicalRealPath)
        )
    }
}

struct StubRunningApplicationsPort: RunningApplicationsPort {
    var runningBundleIDs: Set<String> = []
    var programPaths: [String]? = []

    func runningApps() -> RunningApps {
        RunningApps(bundleIDs: runningBundleIDs, programPaths: programPaths)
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
