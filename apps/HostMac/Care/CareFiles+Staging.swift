import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    func stageAndRemoveRegularFile(
        in parentFD: Int32,
        leafName: String,
        expectedIdentity: CareFileIdentity?
    ) -> Result<Void, CareFileMutationError> {
        let stageDirName = ".vetro-care-stage-\(UUID().uuidString)"
        guard mkdirat(parentFD, stageDirName, mode_t(0o700)) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        defer { _ = unlinkat(parentFD, stageDirName, AT_REMOVEDIR) }

        let stageFD = openat(parentFD, stageDirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        defer { close(stageFD) }

        var stageStat = stat()
        guard fstat(stageFD, &stageStat) == 0,
              (stageStat.st_mode & S_IFMT) == S_IFDIR,
              stageStat.st_uid == geteuid(),
              (stageStat.st_mode & 0o077) == 0
        else {
            return .failure(CareFileMutationError(.permissionDenied))
        }

        let stagedName = "item-\(UUID().uuidString)"
        guard renameat(parentFD, leafName, stageFD, stagedName) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }

        if let rejection = verifyStagedRegularFile(
            in: stageFD,
            stagedName: stagedName,
            expectedIdentity: expectedIdentity
        ) {
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: stagedName,
                to: parentFD,
                originalName: leafName
            )
            return .failure(CareFileMutationError(rejection, recoveryPath: recoveryPath))
        }

        guard unlinkat(stageFD, stagedName, 0) == 0 else {
            let err = errno
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: stagedName,
                to: parentFD,
                originalName: leafName
            )
            return .failure(CareFileMutationError(Self.mapErrno(err), recoveryPath: recoveryPath))
        }
        return .success(())
    }

    func stageAndTrashAppBundle(
        in parentFD: Int32,
        bundleName: String,
        expectedIdentity: CareFileIdentity?,
        expectedBundleID: String?
    ) -> Result<URL, CareFileMutationError> {
        let stageDirName = ".vetro-care-stage-\(UUID().uuidString)"
        guard mkdirat(parentFD, stageDirName, mode_t(0o700)) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        defer { _ = unlinkat(parentFD, stageDirName, AT_REMOVEDIR) }

        let stageFD = openat(parentFD, stageDirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        defer { close(stageFD) }

        var stageStat = stat()
        guard fstat(stageFD, &stageStat) == 0,
              (stageStat.st_mode & S_IFMT) == S_IFDIR,
              stageStat.st_uid == geteuid(),
              (stageStat.st_mode & 0o077) == 0
        else {
            return .failure(CareFileMutationError(.permissionDenied))
        }

        guard renameat(parentFD, bundleName, stageFD, bundleName) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }

        if let rejection = verifyStagedAppBundle(
            in: stageFD,
            bundleName: bundleName,
            expectedIdentity: expectedIdentity,
            expectedBundleID: expectedBundleID
        ) {
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: bundleName,
                to: parentFD,
                originalName: bundleName
            )
            return .failure(CareFileMutationError(rejection, recoveryPath: recoveryPath))
        }

        switch moveStagedBundleToVerifiedTrash(
            from: stageFD,
            stageDevice: stageStat.st_dev,
            bundleName: bundleName
        ) {
        case let .success(url):
            return .success(url)
        case let .failure(reason):
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: bundleName,
                to: parentFD,
                originalName: bundleName
            )
            return .failure(CareFileMutationError(reason, recoveryPath: recoveryPath))
        }
    }

    private func restoreStagedEntry(
        from stageFD: Int32,
        stagedName: String,
        to parentFD: Int32,
        originalName: String
    ) -> String? {
        onBeforeStageRestore?()
        if renameatx_np(stageFD, stagedName, parentFD, originalName, UInt32(RENAME_EXCL)) == 0 {
            return nil
        }
        for _ in 0 ..< 8 {
            let recoveryName = Self.makeVisibleRecoveryName(
                for: originalName,
                suffix: String(UUID().uuidString.prefix(8))
            )
            if renameatx_np(stageFD, stagedName, parentFD, recoveryName, UInt32(RENAME_EXCL)) == 0 {
                if let parentPath = Self.pathForOpenDescriptor(parentFD) {
                    return CarePathNormalizer.join(parentPath, recoveryName)
                }
                return recoveryName
            }
        }
        if let stagePath = Self.pathForOpenDescriptor(stageFD) {
            return CarePathNormalizer.join(stagePath, stagedName)
        }
        return stagedName
    }

    static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        var bytesUsed = 0
        var out = ""
        for scalar in text.unicodeScalars {
            let scalarLen = scalar.utf8.count
            if bytesUsed + scalarLen > maxBytes {
                break
            }
            out.unicodeScalars.append(scalar)
            bytesUsed += scalarLen
        }
        return out
    }

    static func makeVisibleRecoveryName(for originalName: String, suffix: String) -> String {
        let isApp = originalName.lowercased().hasSuffix(".app")
        let stripped = String(originalName.drop(while: { $0 == "." }))
        let stemSource = isApp ? String(stripped.dropLast(4)) : stripped
        let prefix = "vetro-recovered-\(suffix)-"
        let extSuffix = isApp ? ".app" : ""
        let maxStemBytes = max(1, 200 - prefix.utf8.count - extSuffix.utf8.count)
        let boundedStem = truncateUTF8(stemSource, maxBytes: maxStemBytes)
        let safeStem = boundedStem.isEmpty ? "item" : boundedStem
        return "\(prefix)\(safeStem)\(extSuffix)"
    }

    static func makeBoundedTrashCollisionName(for bundleName: String, suffix: String) -> String {
        let isApp = bundleName.lowercased().hasSuffix(".app")
        let extSuffix: String
        let rawStem: String
        if isApp {
            extSuffix = String(bundleName.suffix(4))
            rawStem = String(bundleName.dropLast(4))
        } else {
            let url = URL(fileURLWithPath: bundleName)
            let rawExt = url.pathExtension
            extSuffix = rawExt.isEmpty ? "" : ".\(truncateUTF8(rawExt, maxBytes: 16))"
            rawStem = url.deletingPathExtension().lastPathComponent
        }
        let cleanStem = String(rawStem.drop(while: { $0 == "." }))
        let tagSuffix = "-\(suffix)\(extSuffix)"
        let maxStemBytes = max(1, 240 - tagSuffix.utf8.count)
        let boundedStem = truncateUTF8(cleanStem, maxBytes: maxStemBytes)
        let safeStem = boundedStem.isEmpty ? "App" : boundedStem
        return "\(safeStem)\(tagSuffix)"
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

    private func moveStagedBundleToVerifiedTrash(
        from stageFD: Int32,
        stageDevice: dev_t,
        bundleName: String
    ) -> Result<URL, CareDenialReason> {
        let trashFD: Int32
        let fallbackTrashPath: String
        switch openVerifiedTrashDirectory(forStageFD: stageFD, stageDevice: stageDevice) {
        case let .success(opened):
            trashFD = opened.fd
            fallbackTrashPath = opened.path
        case let .failure(reason):
            return .failure(reason)
        }
        defer { close(trashFD) }

        let resolvedTrashPath = pathForDescriptor(trashFD) ?? fallbackTrashPath
        onBeforeTrashRename?()

        let movedName: String
        if renameatx_np(stageFD, bundleName, trashFD, bundleName, UInt32(RENAME_EXCL)) == 0 {
            movedName = bundleName
        } else {
            let initialErr = errno
            guard initialErr == EEXIST else {
                return .failure(Self.mapErrno(initialErr))
            }
            var placedName: String?
            var lastErr = initialErr
            for _ in 0 ..< 8 {
                let candidate = Self.makeBoundedTrashCollisionName(
                    for: bundleName,
                    suffix: String(UUID().uuidString.prefix(8))
                )
                if renameatx_np(stageFD, bundleName, trashFD, candidate, UInt32(RENAME_EXCL)) == 0 {
                    placedName = candidate
                    break
                }
                lastErr = errno
                if lastErr != EEXIST {
                    return .failure(Self.mapErrno(lastErr))
                }
            }
            guard let placedName else {
                return .failure(Self.mapErrno(lastErr))
            }
            movedName = placedName
        }
        return .success(
            URL(fileURLWithPath: resolvedTrashPath, isDirectory: true)
                .appendingPathComponent(movedName, isDirectory: true)
        )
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

    static func openVerifiedTrashDirectory(
        forStageFD stageFD: Int32,
        stageDevice: dev_t,
        homeDirectoryPath: String,
        uid: uid_t = geteuid(),
        mountPathProvider: @Sendable (Int32) -> String? = mountPath(forOpenDescriptor:)
    ) -> Result<(fd: Int32, path: String), CareDenialReason> {
        let normalizedHome = CarePathNormalizer.normalizeAbsolutePath(homeDirectoryPath)
        let homeFD: Int32
        switch openDirectoryNoFollow(at: normalizedHome) {
        case let .success(opened):
            homeFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        defer { close(homeFD) }

        var homeStat = stat()
        guard fstat(homeFD, &homeStat) == 0, (homeStat.st_mode & S_IFMT) == S_IFDIR else {
            return .failure(.permissionDenied)
        }
        if homeStat.st_dev == stageDevice {
            let trashPath = CarePathNormalizer.join(normalizedHome, ".Trash")
            return openOrCreateChildDirectory(
                in: homeFD,
                name: ".Trash",
                expectedDevice: stageDevice,
                allowedUIDs: [uid],
                openFlags: O_RDONLY | O_DIRECTORY | O_NOFOLLOW
            ).map { (fd: $0, path: trashPath) }
        }
        guard let mountPath = mountPathProvider(stageFD) else {
            return .failure(.permissionDenied)
        }
        return openVerifiedVolumeTrash(atMountPath: mountPath, expectedDevice: stageDevice, uid: uid)
    }

    static func openVerifiedVolumeTrash(
        atMountPath mountPath: String,
        expectedDevice: dev_t,
        uid: uid_t = geteuid()
    ) -> Result<(fd: Int32, path: String), CareDenialReason> {
        let normalizedMount = CarePathNormalizer.normalizeAbsolutePath(mountPath)
        let mountFD: Int32
        switch openDirectoryNoFollow(at: normalizedMount) {
        case let .success(opened):
            mountFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        defer { close(mountFD) }

        var mountStat = stat()
        guard fstat(mountFD, &mountStat) == 0,
              (mountStat.st_mode & S_IFMT) == S_IFDIR,
              mountStat.st_dev == expectedDevice
        else {
            return .failure(.permissionDenied)
        }
        let trashesFD: Int32
        switch openOrCreateChildDirectory(
            in: mountFD,
            name: ".Trashes",
            expectedDevice: expectedDevice,
            allowedUIDs: [uid, 0, 99],
            openFlags: O_SEARCH | O_DIRECTORY | O_NOFOLLOW
        ) {
        case let .success(opened):
            trashesFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        defer { close(trashesFD) }
        let uidString = String(uid)
        let volumeTrashPath = CarePathNormalizer.join(
            CarePathNormalizer.join(normalizedMount, ".Trashes"),
            uidString
        )
        return openOrCreateChildDirectory(
            in: trashesFD,
            name: uidString,
            expectedDevice: expectedDevice,
            allowedUIDs: [uid],
            openFlags: O_RDONLY | O_DIRECTORY | O_NOFOLLOW
        ).map { (fd: $0, path: volumeTrashPath) }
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
}
