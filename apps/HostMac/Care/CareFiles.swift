import AppKit
import CoreProtocol
import Darwin
import Foundation

struct CareFileAttributes: Equatable, Sendable {
    let candidatePath: String
    let resolvedPath: String
    let sizeBytes: UInt64
    let isRegularFile: Bool
    let isDirectory: Bool
    let isSymlink: Bool
    let hasSymlinkAncestor: Bool
    let isRestricted: Bool
    let isReadableAndWritable: Bool
    let isWritable: Bool
}

struct CareAppBundleMetadata: Equatable, Sendable {
    let name: String
    let bundleID: String?
}

struct CareDirectorySizeResult: Equatable, Sendable {
    let bytes: UInt64
    let didHitTimeLimit: Bool
}

protocol RunningApplicationsPort: Sendable {
    func isBundleRunning(bundleID: String?, bundlePath: String) -> Bool
}

struct WorkspaceRunningApplicationsPort: RunningApplicationsPort {
    func isBundleRunning(bundleID: String?, bundlePath: String) -> Bool {
        let normalizedTarget = URL(fileURLWithPath: bundlePath).standardizedFileURL.resolvingSymlinksInPath().path
        let lowerBundleID = bundleID?.lowercased()
        for app in NSWorkspace.shared.runningApplications {
            if let lowerBundleID, let runningID = app.bundleIdentifier?.lowercased(), runningID == lowerBundleID {
                return true
            }
            if let runningURL = app.bundleURL {
                let runningPath = runningURL.standardizedFileURL.resolvingSymlinksInPath().path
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
    func directoryEntries(at path: String) -> Result<[String], CareDenialReason>
    func attributes(at path: String, withinRoot rootPath: String?) -> Result<CareFileAttributes, CareDenialReason>
    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult
    func readAppBundleMetadata(at bundlePath: String) -> CareAppBundleMetadata
    func remove(at path: String, withinRoot rootPath: String) -> Result<Void, CareDenialReason>
    func trash(at path: String) -> Result<URL, CareDenialReason>
}

struct CareFiles: CareFilePort {
    private static let restrictedFlagMask: UInt32 = 0x0008_0000 | UInt32(SF_IMMUTABLE) | UInt32(UF_IMMUTABLE)

    private let trashDirectoryOverride: URL?

    init(trashDirectoryOverride: URL? = nil) {
        self.trashDirectoryOverride = trashDirectoryOverride?.standardizedFileURL
    }

    static func canonicalRealPath(_ path: String) -> String {
        resolveRealPath(of: path) ?? URL(fileURLWithPath: path).standardizedFileURL.path
    }

    func directoryEntries(at path: String) -> Result<[String], CareDenialReason> {
        guard let dir = opendir(path) else {
            return .failure(Self.mapErrno(errno))
        }
        defer { closedir(dir) }
        var names: [String] = []
        while let entryPtr = readdir(dir) {
            let name = withUnsafePointer(to: entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { cStr in
                    String(cString: cStr)
                }
            }
            if name == "." || name == ".." {
                continue
            }
            names.append(name)
        }
        return .success(names.sorted())
    }

    func attributes(at path: String, withinRoot rootPath: String?) -> Result<CareFileAttributes, CareDenialReason> {
        var fileStat = stat()
        guard lstat(path, &fileStat) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        let mode = fileStat.st_mode & S_IFMT
        let isSymlink = mode == S_IFLNK
        let isRegularFile = mode == S_IFREG
        let isDirectory = mode == S_IFDIR
        let hasSymlinkAncestor = Self.detectSymlinkAncestor(for: path, startingAfterRoot: rootPath)
        let resolvedPath = Self.resolveRealPath(of: path) ?? path
        let isRestricted = (fileStat.st_flags & Self.restrictedFlagMask) != 0
        let parentPath = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let parentWritable = access(parentPath, W_OK | X_OK) == 0
        let selfWritable = access(path, W_OK) == 0
        let selfReadable = access(path, R_OK) == 0
        let isReadableAndWritable = selfReadable && selfWritable && parentWritable
        let isWritable = selfWritable && parentWritable
        let sizeBytes = isRegularFile ? UInt64(max(0, fileStat.st_size)) : 0
        return .success(CareFileAttributes(
            candidatePath: path,
            resolvedPath: resolvedPath,
            sizeBytes: sizeBytes,
            isRegularFile: isRegularFile,
            isDirectory: isDirectory,
            isSymlink: isSymlink,
            hasSymlinkAncestor: hasSymlinkAncestor,
            isRestricted: isRestricted,
            isReadableAndWritable: isReadableAndWritable,
            isWritable: isWritable
        ))
    }

    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        var rootStat = stat()
        guard lstat(path, &rootStat) == 0 else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false)
        }
        let rootMode = rootStat.st_mode & S_IFMT
        if rootMode == S_IFLNK {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false)
        }
        if rootMode == S_IFREG {
            return CareDirectorySizeResult(bytes: UInt64(max(0, rootStat.st_size)), didHitTimeLimit: false)
        }
        guard rootMode == S_IFDIR else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false)
        }
        return walkDirectorySize(rootPath: path, deadline: deadline, now: now)
    }

    func readAppBundleMetadata(at bundlePath: String) -> CareAppBundleMetadata {
        let fallbackName = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
        let infoURL = URL(fileURLWithPath: bundlePath)
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return CareAppBundleMetadata(name: fallbackName, bundleID: nil)
        }
        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (trimmedName?.isEmpty == false ? trimmedName : nil) ?? fallbackName
        let rawBundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = rawBundleID?.isEmpty == false ? rawBundleID : nil
        return CareAppBundleMetadata(name: resolvedName, bundleID: bundleID)
    }

    func remove(at path: String, withinRoot rootPath: String) -> Result<Void, CareDenialReason> {
        guard let rootParts = CarePathNormalizer.components(of: rootPath),
              let targetParts = CarePathNormalizer.components(of: path),
              CarePathNormalizer.isStrictDescendant(targetParts, of: rootParts)
        else {
            return .failure(.outsideAllowlist)
        }
        let relativeParts = Array(targetParts.dropFirst(rootParts.count))
        guard let leafName = relativeParts.last else {
            return .failure(.outsideAllowlist)
        }
        let parentFD = open(rootPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parentFD >= 0 else {
            return .failure(Self.mapErrno(errno))
        }
        var currentFD = parentFD
        defer { close(currentFD) }

        for directoryName in relativeParts.dropLast() {
            let nextFD = openat(currentFD, directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard nextFD >= 0 else {
                let err = errno
                return .failure(err == ELOOP ? .symlink : Self.mapErrno(err))
            }
            close(currentFD)
            currentFD = nextFD
        }
        var leafStat = stat()
        guard fstatat(currentFD, leafName, &leafStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        let leafMode = leafStat.st_mode & S_IFMT
        if leafMode == S_IFLNK {
            return .failure(.symlink)
        }
        guard leafMode == S_IFREG else {
            return .failure(.notRegularFile)
        }
        guard (leafStat.st_flags & Self.restrictedFlagMask) == 0 else {
            return .failure(.systemProtected)
        }
        guard unlinkat(currentFD, leafName, 0) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        return .success(())
    }

    func trash(at path: String) -> Result<URL, CareDenialReason> {
        let sourceURL = URL(fileURLWithPath: path, isDirectory: true)
        if let trashDirectoryOverride {
            return moveToTestTrash(sourceURL: sourceURL, trashDirectory: trashDirectoryOverride)
        }
        var resultingURL: NSURL?
        do {
            try FileManager.default.trashItem(at: sourceURL, resultingItemURL: &resultingURL)
            return .success((resultingURL as URL?) ?? sourceURL)
        } catch let error as NSError {
            return .failure(Self.mapCocoaError(error))
        }
    }

    private func walkDirectorySize(
        rootPath: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        var total: UInt64 = 0
        var stack: [String] = [rootPath]
        while let current = stack.popLast() {
            if now() >= deadline {
                return CareDirectorySizeResult(bytes: total, didHitTimeLimit: true)
            }
            guard case let .success(children) = directoryEntries(at: current) else {
                continue
            }
            for child in children {
                if now() >= deadline {
                    return CareDirectorySizeResult(bytes: total, didHitTimeLimit: true)
                }
                let childPath = CarePathNormalizer.join(current, child)
                var childStat = stat()
                guard lstat(childPath, &childStat) == 0 else {
                    continue
                }
                let mode = childStat.st_mode & S_IFMT
                if mode == S_IFREG {
                    let (sum, overflow) = total.addingReportingOverflow(UInt64(max(0, childStat.st_size)))
                    total = overflow ? UInt64.max : sum
                } else if mode == S_IFDIR {
                    stack.append(childPath)
                }
            }
        }
        return CareDirectorySizeResult(bytes: total, didHitTimeLimit: false)
    }

    private func moveToTestTrash(sourceURL: URL, trashDirectory: URL) -> Result<URL, CareDenialReason> {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
            var destination = trashDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: true)
            if fileManager.fileExists(atPath: destination.path) {
                let stem = sourceURL.deletingPathExtension().lastPathComponent
                let ext = sourceURL.pathExtension
                let uniqueName = ext.isEmpty ? "\(stem)-\(UUID().uuidString)" : "\(stem)-\(UUID().uuidString).\(ext)"
                destination = trashDirectory.appendingPathComponent(uniqueName, isDirectory: true)
            }
            try fileManager.moveItem(at: sourceURL, to: destination)
            return .success(destination)
        } catch let error as NSError {
            return .failure(Self.mapCocoaError(error))
        }
    }

    private static func detectSymlinkAncestor(for path: String, startingAfterRoot rootPath: String?) -> Bool {
        guard let parts = CarePathNormalizer.components(of: path), parts.count > 1 else {
            return false
        }
        let startIndex: Int = if let rootPath,
                                 let rootParts = CarePathNormalizer.components(of: rootPath),
                                 CarePathNormalizer.isStrictDescendant(parts, of: rootParts) {
            rootParts.count
        } else {
            0
        }
        var current = ""
        for idx in 0 ..< (parts.count - 1) {
            current += "/\(parts[idx])"
            if idx < startIndex {
                continue
            }
            var ancestorStat = stat()
            if lstat(current, &ancestorStat) == 0, (ancestorStat.st_mode & S_IFMT) == S_IFLNK {
                return true
            }
        }
        return false
    }

    private static func resolveRealPath(of path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func mapErrno(_ code: Int32) -> CareDenialReason {
        switch code {
        case ENOENT: .disappeared
        case EACCES, EPERM, EROFS: .permissionDenied
        case ELOOP: .symlink
        case EISDIR, ENOTDIR: .notRegularFile
        default: .removalFailed
        }
    }

    private static func mapCocoaError(_ error: NSError) -> CareDenialReason {
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return .permissionDenied
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .disappeared
            default:
                return .removalFailed
            }
        }
        if error.domain == NSPOSIXErrorDomain {
            return mapErrno(Int32(error.code))
        }
        return .removalFailed
    }
}

struct InertCareFilePort: CareFilePort {
    func directoryEntries(at _: String) -> Result<[String], CareDenialReason> {
        .success([])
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

    func readAppBundleMetadata(at bundlePath: String) -> CareAppBundleMetadata {
        CareAppBundleMetadata(
            name: URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent,
            bundleID: nil
        )
    }

    func remove(at _: String, withinRoot _: String) -> Result<Void, CareDenialReason> {
        .failure(.permissionDenied)
    }

    func trash(at _: String) -> Result<URL, CareDenialReason> {
        .failure(.permissionDenied)
    }
}
