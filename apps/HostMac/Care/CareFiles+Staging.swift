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
        in rootFD: Int32,
        bundleName: String,
        expectedIdentity: CareFileIdentity?,
        expectedBundleID: String?,
        moveStagedBundle: (URL) -> Result<URL, CareDenialReason>
    ) -> Result<URL, CareFileMutationError> {
        let stageDirName = ".vetro-care-stage-\(UUID().uuidString)"
        guard mkdirat(rootFD, stageDirName, mode_t(0o700)) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        defer { _ = unlinkat(rootFD, stageDirName, AT_REMOVEDIR) }

        let stageFD = openat(rootFD, stageDirName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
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

        guard renameat(rootFD, bundleName, stageFD, bundleName) == 0 else {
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
                to: rootFD,
                originalName: bundleName
            )
            return .failure(CareFileMutationError(rejection, recoveryPath: recoveryPath))
        }

        guard let stageDirPath = Self.pathForOpenDescriptor(stageFD) else {
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: bundleName,
                to: rootFD,
                originalName: bundleName
            )
            return .failure(CareFileMutationError(.removalFailed, recoveryPath: recoveryPath))
        }
        let stagedBundleURL = URL(fileURLWithPath: stageDirPath, isDirectory: true)
            .appendingPathComponent(bundleName, isDirectory: true)
        switch moveStagedBundle(stagedBundleURL) {
        case let .success(url):
            return .success(url)
        case let .failure(reason):
            let recoveryPath = restoreStagedEntry(
                from: stageFD,
                stagedName: bundleName,
                to: rootFD,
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
            let recoveryName = "\(originalName).vetro-recovered-\(UUID().uuidString.prefix(8))"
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
}
