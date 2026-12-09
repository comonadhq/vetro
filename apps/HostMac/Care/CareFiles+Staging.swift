import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    func stageAndRemoveRegularFile(
        in parentFD: Int32,
        leafName: String,
        expectedIdentity: CareFileIdentity?
    ) -> Result<Void, CareDenialReason> {
        let stageDirName = ".vetro-care-stage-\(UUID().uuidString)"
        guard mkdirat(parentFD, stageDirName, mode_t(0o700)) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        defer { _ = unlinkat(parentFD, stageDirName, AT_REMOVEDIR) }

        let stageFD = openat(parentFD, stageDirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else {
            return .failure(Self.mapErrno(errno))
        }
        defer { close(stageFD) }

        var stageStat = stat()
        guard fstat(stageFD, &stageStat) == 0,
              (stageStat.st_mode & S_IFMT) == S_IFDIR,
              stageStat.st_uid == geteuid(),
              (stageStat.st_mode & 0o077) == 0
        else {
            return .failure(.permissionDenied)
        }

        let stagedName = "item-\(UUID().uuidString)"
        guard renameat(parentFD, leafName, stageFD, stagedName) == 0 else {
            return .failure(Self.mapErrno(errno))
        }

        if let rejection = verifyStagedRegularFile(
            in: stageFD,
            stagedName: stagedName,
            expectedIdentity: expectedIdentity
        ) {
            _ = renameatx_np(stageFD, stagedName, parentFD, leafName, UInt32(RENAME_EXCL))
            return .failure(rejection)
        }

        guard unlinkat(stageFD, stagedName, 0) == 0 else {
            let err = errno
            _ = renameatx_np(stageFD, stagedName, parentFD, leafName, UInt32(RENAME_EXCL))
            return .failure(Self.mapErrno(err))
        }
        return .success(())
    }

    func stageAndTrashAppBundle(
        in rootFD: Int32,
        bundleName: String,
        expectedIdentity: CareFileIdentity?,
        expectedBundleID: String?,
        moveStagedBundle: (URL) -> Result<URL, CareDenialReason>
    ) -> Result<URL, CareDenialReason> {
        let stageDirName = ".vetro-care-stage-\(UUID().uuidString)"
        guard mkdirat(rootFD, stageDirName, mode_t(0o700)) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        defer { _ = unlinkat(rootFD, stageDirName, AT_REMOVEDIR) }

        let stageFD = openat(rootFD, stageDirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else {
            return .failure(Self.mapErrno(errno))
        }
        defer { close(stageFD) }

        var stageStat = stat()
        guard fstat(stageFD, &stageStat) == 0,
              (stageStat.st_mode & S_IFMT) == S_IFDIR,
              stageStat.st_uid == geteuid(),
              (stageStat.st_mode & 0o077) == 0
        else {
            return .failure(.permissionDenied)
        }

        guard renameat(rootFD, bundleName, stageFD, bundleName) == 0 else {
            return .failure(Self.mapErrno(errno))
        }

        if let rejection = verifyStagedAppBundle(
            in: stageFD,
            bundleName: bundleName,
            expectedIdentity: expectedIdentity,
            expectedBundleID: expectedBundleID
        ) {
            _ = renameatx_np(stageFD, bundleName, rootFD, bundleName, UInt32(RENAME_EXCL))
            return .failure(rejection)
        }

        guard let stageDirPath = Self.pathForOpenDescriptor(stageFD) else {
            _ = renameatx_np(stageFD, bundleName, rootFD, bundleName, UInt32(RENAME_EXCL))
            return .failure(.removalFailed)
        }
        let stagedBundleURL = URL(fileURLWithPath: stageDirPath, isDirectory: true)
            .appendingPathComponent(bundleName, isDirectory: true)
        let moveResult = moveStagedBundle(stagedBundleURL)
        if case .failure = moveResult {
            _ = renameatx_np(stageFD, bundleName, rootFD, bundleName, UInt32(RENAME_EXCL))
        }
        return moveResult
    }

    private func verifyStagedAppBundle(
        in stageFD: Int32,
        bundleName: String,
        expectedIdentity: CareFileIdentity?,
        expectedBundleID: String?
    ) -> CareDenialReason? {
        var stagedStat = stat()
        guard fstatat(stageFD, bundleName, &stagedStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return Self.mapErrno(errno)
        }
        let mode = stagedStat.st_mode & S_IFMT
        if mode == S_IFLNK {
            return .symlink
        }
        guard mode == S_IFDIR else {
            return .notAppBundle
        }
        guard (stagedStat.st_flags & Self.restrictedFlagMask) == 0 else {
            return .systemProtected
        }
        if let expectedIdentity {
            let identity = CareFileIdentity(device: UInt64(stagedStat.st_dev), inode: UInt64(stagedStat.st_ino))
            if identity != expectedIdentity {
                return .disappeared
            }
        }
        let bundleFD = openat(stageFD, bundleName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard bundleFD >= 0 else {
            return .notAppBundle
        }
        defer { close(bundleFD) }
        let contentsFD = openat(bundleFD, "Contents", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard contentsFD >= 0 else {
            return .notAppBundle
        }
        defer { close(contentsFD) }
        let fallbackName = URL(fileURLWithPath: bundleName).deletingPathExtension().lastPathComponent
        let metadata = Self.readAppBundleMetadata(inContentsFD: contentsFD, fallbackName: fallbackName)
        guard metadata.isValidAppBundle else {
            return .notAppBundle
        }
        if let expectedBundleID, metadata.bundleID != expectedBundleID {
            return .disappeared
        }
        return nil
    }

    static func openVerifiedTrashParent(
        path: String,
        withinRoot rootPath: String?,
        expectedRootIdentity: CareFileIdentity?
    ) -> Result<(parentFD: Int32, bundleName: String), CareDenialReason> {
        guard let rootPath,
              let rootParts = CarePathNormalizer.components(of: rootPath),
              let targetParts = CarePathNormalizer.components(of: path),
              CarePathNormalizer.isExactStrictDescendant(targetParts, of: rootParts),
              let bundleName = targetParts.last
        else {
            return .failure(.outsideAllowlist)
        }
        let rootFD: Int32
        switch openDirectoryNoFollow(components: rootParts) {
        case let .success(opened):
            rootFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        var rootStat = stat()
        guard fstat(rootFD, &rootStat) == 0, (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            close(rootFD)
            return .failure(.symlink)
        }
        if let expectedRootIdentity {
            let liveRootID = CareFileIdentity(device: UInt64(rootStat.st_dev), inode: UInt64(rootStat.st_ino))
            guard liveRootID == expectedRootIdentity else {
                close(rootFD)
                return .failure(.symlink)
            }
        }
        let relativeParent = Array(targetParts[rootParts.count ..< (targetParts.count - 1)])
        switch openRelativeDirectoryNoFollow(
            from: rootFD,
            relativeComponents: relativeParent,
            closeStartOnExit: true
        ) {
        case let .success(parentFD):
            return .success((parentFD, bundleName))
        case let .failure(reason):
            return .failure(reason)
        }
    }

    static func openVerifiedDescendantDirectory(
        rootComponents: [String],
        relativeComponents: [String]
    ) -> Result<Int32, CareDenialReason> {
        let rootFD: Int32
        switch openDirectoryNoFollow(components: rootComponents) {
        case let .success(opened):
            rootFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        return openRelativeDirectoryNoFollow(
            from: rootFD,
            relativeComponents: relativeComponents,
            closeStartOnExit: true
        )
    }

    static func openRelativeDirectoryNoFollow(
        from startFD: Int32,
        relativeComponents: [String],
        closeStartOnExit: Bool
    ) -> Result<Int32, CareDenialReason> {
        var currentFD = startFD
        var ownsCurrent = closeStartOnExit
        for component in relativeComponents {
            let nextFD = openat(currentFD, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard nextFD >= 0 else {
                let err = errno
                var compStat = stat()
                let isSymlink = fstatat(currentFD, component, &compStat, AT_SYMLINK_NOFOLLOW) == 0
                    && (compStat.st_mode & S_IFMT) == S_IFLNK
                if ownsCurrent { close(currentFD) }
                return .failure(isSymlink || err == ELOOP ? .symlink : mapErrno(err))
            }
            if ownsCurrent { close(currentFD) }
            currentFD = nextFD
            ownsCurrent = true
        }
        return .success(currentFD)
    }

    static func readAttributes(
        in parentFD: Int32,
        leafName: String,
        candidatePath: String
    ) -> Result<CareFileAttributes, CareDenialReason> {
        var fileStat = stat()
        guard fstatat(parentFD, leafName, &fileStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(mapErrno(errno))
        }
        let mode = fileStat.st_mode & S_IFMT
        let isSymlink = mode == S_IFLNK
        let isRegularFile = mode == S_IFREG
        let isDirectory = mode == S_IFDIR
        let isRestricted = (fileStat.st_flags & restrictedFlagMask) != 0
        let identity = CareFileIdentity(device: UInt64(fileStat.st_dev), inode: UInt64(fileStat.st_ino))
        if isSymlink {
            return .success(CareFileAttributes(
                candidatePath: candidatePath,
                resolvedPath: candidatePath,
                identity: identity,
                sizeBytes: 0,
                isRegularFile: false,
                isDirectory: false,
                isSymlink: true,
                hasSymlinkAncestor: false,
                isRestricted: isRestricted,
                isReadableAndWritable: false,
                isWritable: false
            ))
        }
        let parentWritable = faccessat(parentFD, ".", W_OK | X_OK, 0) == 0
        let selfWritable = faccessat(parentFD, leafName, W_OK, 0) == 0
        let selfReadable = faccessat(parentFD, leafName, R_OK, 0) == 0
        let resolvedParent = pathForOpenDescriptor(parentFD)
            ?? URL(fileURLWithPath: candidatePath).deletingLastPathComponent().path
        let resolvedPath = CarePathNormalizer.join(resolvedParent, leafName)
        let sizeBytes = isRegularFile ? UInt64(max(0, fileStat.st_size)) : 0
        return .success(CareFileAttributes(
            candidatePath: candidatePath,
            resolvedPath: resolvedPath,
            identity: identity,
            sizeBytes: sizeBytes,
            isRegularFile: isRegularFile,
            isDirectory: isDirectory,
            isSymlink: false,
            hasSymlinkAncestor: false,
            isRestricted: isRestricted,
            isReadableAndWritable: selfReadable && selfWritable && parentWritable,
            isWritable: selfWritable && parentWritable
        ))
    }

    private static func pathForOpenDescriptor(_ fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else {
            return nil
        }
        return buffer.withUnsafeBufferPointer { ptr in
            ptr.baseAddress.map { String(cString: $0) }
        }
    }

    private func verifyStagedRegularFile(
        in stageFD: Int32,
        stagedName: String,
        expectedIdentity: CareFileIdentity?
    ) -> CareDenialReason? {
        var stagedStat = stat()
        guard fstatat(stageFD, stagedName, &stagedStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return Self.mapErrno(errno)
        }
        let mode = stagedStat.st_mode & S_IFMT
        if mode == S_IFLNK {
            return .symlink
        }
        guard mode == S_IFREG else {
            return .notRegularFile
        }
        guard (stagedStat.st_flags & Self.restrictedFlagMask) == 0 else {
            return .systemProtected
        }
        if let expectedIdentity {
            let identity = CareFileIdentity(device: UInt64(stagedStat.st_dev), inode: UInt64(stagedStat.st_ino))
            if identity != expectedIdentity {
                return .disappeared
            }
        }
        return nil
    }

    func moveToTestTrash(sourceURL: URL, trashDirectory: URL) -> Result<URL, CareDenialReason> {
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

    static func detectSymlinkAncestor(for path: String) -> Bool {
        guard let parts = CarePathNormalizer.components(of: path), parts.count > 1 else {
            return false
        }
        var current = ""
        for idx in 0 ..< (parts.count - 1) {
            current += "/\(parts[idx])"
            var ancestorStat = stat()
            if lstat(current, &ancestorStat) == 0, (ancestorStat.st_mode & S_IFMT) == S_IFLNK {
                return true
            }
        }
        return false
    }

    static func resolveRealPath(of path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func mapErrno(_ code: Int32) -> CareDenialReason {
        switch code {
        case ENOENT: .disappeared
        case EACCES, EPERM, EROFS: .permissionDenied
        case ELOOP: .symlink
        case EISDIR, ENOTDIR: .notRegularFile
        default: .removalFailed
        }
    }

    static func mapCocoaError(_ error: NSError) -> CareDenialReason {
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
