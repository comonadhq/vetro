import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    func openVerifiedTrashDirectory(
        forStageFD stageFD: Int32,
        stageDevice: dev_t
    ) -> Result<(fd: Int32, path: String), CareDenialReason> {
        let uid = geteuid()
        if let trashDirectoryOverride {
            let normalized = CarePathNormalizer.normalizeAbsolutePath(trashDirectoryOverride.path)
            guard let parts = CarePathNormalizer.components(of: normalized),
                  let leafName = parts.last
            else {
                return .failure(.outsideAllowlist)
            }
            let trashParentFD: Int32
            switch Self.openDirectoryNoFollow(components: Array(parts.dropLast())) {
            case let .success(opened):
                trashParentFD = opened
            case let .failure(reason):
                return .failure(reason)
            }
            defer { close(trashParentFD) }
            return Self.openOrCreateChildDirectory(
                in: trashParentFD,
                name: leafName,
                expectedDevice: stageDevice,
                allowedUIDs: [uid],
                openFlags: O_RDONLY | O_DIRECTORY | O_NOFOLLOW
            ).map { (fd: $0, path: normalized) }
        }
        return Self.openVerifiedTrashDirectory(
            forStageFD: stageFD,
            stageDevice: stageDevice,
            homeDirectoryPath: homeDirectoryPath,
            uid: uid,
            mountPathProvider: volumeMountPathForDescriptor
        )
    }

    static func openDirectoryNoFollow(at path: String) -> Result<Int32, CareDenialReason> {
        guard let parts = CarePathNormalizer.components(of: path) else {
            return .failure(.outsideAllowlist)
        }
        return openDirectoryNoFollow(components: parts)
    }

    static func openDirectoryNoFollow(components: [String]) -> Result<Int32, CareDenialReason> {
        var currentFD = open("/", O_RDONLY | O_DIRECTORY)
        guard currentFD >= 0 else {
            return .failure(mapErrno(errno))
        }
        for component in components {
            let nextFD = openat(currentFD, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard nextFD >= 0 else {
                let err = errno
                var compStat = stat()
                let isSymlink = fstatat(currentFD, component, &compStat, AT_SYMLINK_NOFOLLOW) == 0
                    && (compStat.st_mode & S_IFMT) == S_IFLNK
                close(currentFD)
                return .failure(isSymlink || err == ELOOP ? .symlink : mapErrno(err))
            }
            close(currentFD)
            currentFD = nextFD
        }
        return .success(currentFD)
    }

    struct VerifiedTrashParent {
        let parentFD: Int32
        let bundleName: String
        let rootParts: [String]
        let parentParts: [String]
    }

    static func openVerifiedTrashParent(
        path: String,
        withinRoot rootPath: String?,
        expectedRootIdentity: CareFileIdentity?
    ) -> Result<VerifiedTrashParent, CareDenialReason> {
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
            return .success(VerifiedTrashParent(
                parentFD: parentFD,
                bundleName: bundleName,
                rootParts: rootParts,
                parentParts: Array(targetParts.dropLast())
            ))
        case let .failure(reason):
            return .failure(reason)
        }
    }

    static func verifyDescriptorRemainsAtPath(
        _ fd: Int32,
        rootParts: [String],
        expectedParts: [String],
        expectedRootIdentity: CareFileIdentity? = nil
    ) -> CareDenialReason? {
        var liveStat = stat()
        guard fstat(fd, &liveStat) == 0, (liveStat.st_mode & S_IFMT) == S_IFDIR,
              let livePath = pathForOpenDescriptor(fd),
              let liveParts = CarePathNormalizer.components(of: livePath),
              CarePathNormalizer.isEqualOrExactDescendant(liveParts, of: rootParts),
              CarePathNormalizer.pathsEqual(liveParts, expectedParts)
        else {
            return .outsideAllowlist
        }
        let rootFD: Int32
        switch openDirectoryNoFollow(components: rootParts) {
        case let .success(opened):
            rootFD = opened
        case let .failure(reason):
            return reason
        }
        var rootStat = stat()
        guard fstat(rootFD, &rootStat) == 0, (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            close(rootFD)
            return .outsideAllowlist
        }
        if let expectedRootIdentity {
            let liveRootID = CareFileIdentity(device: UInt64(rootStat.st_dev), inode: UInt64(rootStat.st_ino))
            guard liveRootID == expectedRootIdentity else {
                close(rootFD)
                return .symlink
            }
        }
        let relative = Array(liveParts.dropFirst(rootParts.count))
        let reopenedFD: Int32
        switch openRelativeDirectoryNoFollow(from: rootFD, relativeComponents: relative, closeStartOnExit: true) {
        case let .success(opened):
            reopenedFD = opened
        case let .failure(reason):
            return reason
        }
        defer { close(reopenedFD) }
        var reopenedStat = stat()
        guard fstat(reopenedFD, &reopenedStat) == 0,
              reopenedStat.st_dev == liveStat.st_dev,
              reopenedStat.st_ino == liveStat.st_ino
        else {
            return .outsideAllowlist
        }
        return nil
    }

    static func mountPath(forOpenDescriptor fd: Int32) -> String? {
        var fsStat = statfs()
        guard fstatfs(fd, &fsStat) == 0 else {
            return nil
        }
        return withUnsafeBytes(of: fsStat.f_mntonname) { rawBuffer in
            let bytes = rawBuffer.prefix { $0 != 0 }
            guard !bytes.isEmpty else {
                return nil
            }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    static func openOrCreateChildDirectory(
        in parentFD: Int32,
        name: String,
        expectedDevice: dev_t,
        allowedUIDs: Set<uid_t>,
        openFlags: Int32
    ) -> Result<Int32, CareDenialReason> {
        var leafStat = stat()
        if fstatat(parentFD, name, &leafStat, AT_SYMLINK_NOFOLLOW) != 0 {
            let err = errno
            guard err == ENOENT else {
                return .failure(mapErrno(err))
            }
            guard mkdirat(parentFD, name, mode_t(0o700)) == 0 || errno == EEXIST else {
                return .failure(mapErrno(errno))
            }
        } else if (leafStat.st_mode & S_IFMT) == S_IFLNK {
            return .failure(.symlink)
        }

        let dirFD = openat(parentFD, name, openFlags)
        guard dirFD >= 0 else {
            let err = errno
            var checkStat = stat()
            let isSymlink = fstatat(parentFD, name, &checkStat, AT_SYMLINK_NOFOLLOW) == 0
                && (checkStat.st_mode & S_IFMT) == S_IFLNK
            return .failure(isSymlink || err == ELOOP ? .symlink : mapErrno(err))
        }
        var dirStat = stat()
        guard fstat(dirFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              allowedUIDs.contains(dirStat.st_uid),
              dirStat.st_dev == expectedDevice
        else {
            close(dirFD)
            return .failure(.permissionDenied)
        }
        return .success(dirFD)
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
                if ownsCurrent {
                    close(currentFD)
                }
                return .failure(isSymlink || err == ELOOP ? .symlink : mapErrno(err))
            }
            if ownsCurrent {
                close(currentFD)
            }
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
        let parentWritable = faccessat(parentFD, ".", W_OK | X_OK, AT_EACCESS) == 0
        let accessCheck: (readable: Bool, writable: Bool)
        switch checkLeafAccessNoFollow(
            in: parentFD,
            leafName: leafName,
            expectedIdentity: identity,
            isRegularFile: isRegularFile,
            isDirectory: isDirectory
        ) {
        case let .success(result):
            accessCheck = result
        case let .failure(reason):
            return .failure(reason)
        }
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
            isReadableAndWritable: accessCheck.readable && accessCheck.writable && parentWritable,
            isWritable: accessCheck.writable && parentWritable
        ))
    }

    private static func checkLeafAccessNoFollow(
        in parentFD: Int32,
        leafName: String,
        expectedIdentity: CareFileIdentity,
        isRegularFile: Bool,
        isDirectory: Bool
    ) -> Result<(readable: Bool, writable: Bool), CareDenialReason> {
        if isRegularFile {
            let readFD = openat(parentFD, leafName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            if readFD < 0, errno == ELOOP {
                return .failure(.symlink)
            }
            var readable = false
            if readFD >= 0 {
                defer { close(readFD) }
                var fdStat = stat()
                readable = fstat(readFD, &fdStat) == 0
                    && (fdStat.st_mode & S_IFMT) == S_IFREG
                    && CareFileIdentity(device: UInt64(fdStat.st_dev), inode: UInt64(fdStat.st_ino)) == expectedIdentity
            }
            let writeFD = openat(parentFD, leafName, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
            if writeFD < 0, errno == ELOOP {
                return .failure(.symlink)
            }
            var writable = false
            if writeFD >= 0 {
                defer { close(writeFD) }
                var fdStat = stat()
                writable = fstat(writeFD, &fdStat) == 0
                    && (fdStat.st_mode & S_IFMT) == S_IFREG
                    && CareFileIdentity(device: UInt64(fdStat.st_dev), inode: UInt64(fdStat.st_ino)) == expectedIdentity
            }
            return .success((readable, writable))
        }
        if isDirectory {
            let dirFD = openat(parentFD, leafName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if dirFD < 0 {
                return errno == ELOOP ? .failure(.symlink) : .success((false, false))
            }
            defer { close(dirFD) }
            var fdStat = stat()
            guard fstat(dirFD, &fdStat) == 0,
                  (fdStat.st_mode & S_IFMT) == S_IFDIR,
                  CareFileIdentity(device: UInt64(fdStat.st_dev), inode: UInt64(fdStat.st_ino)) == expectedIdentity
            else {
                return .success((false, false))
            }
            let writable = faccessat(dirFD, ".", W_OK | X_OK, AT_EACCESS) == 0
            return .success((true, writable))
        }
        return .success((false, false))
    }

    static func pathForOpenDescriptor(_ fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else {
            return nil
        }
        return buffer.withUnsafeBufferPointer { ptr in
            ptr.baseAddress.map { String(cString: $0) }
        }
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
