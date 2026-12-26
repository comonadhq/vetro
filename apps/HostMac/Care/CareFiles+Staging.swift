import CoreProtocol
import Darwin
import Foundation

struct StagingSource {
    let parentFD: Int32
    let leafName: String
    let rootParts: [String]
    let parentParts: [String]
    let expectedRootIdentity: CareFileIdentity?
}

struct StagedEntry {
    let stageFD: Int32
    let stageName: String
    let device: dev_t
    let name: String

    func closeAndRemoveStage(in parentFD: Int32) {
        close(stageFD)
        _ = unlinkat(parentFD, stageName, AT_REMOVEDIR)
    }
}

extension CareFiles {
    static let stageNamePrefix = ".vetro-care-stage-"

    private static func openPrivateStage(for source: StagingSource) -> Result<StagedEntry, CareDenialReason> {
        let stageName = stageNamePrefix + UUID().uuidString
        guard mkdirat(source.parentFD, stageName, mode_t(0o700)) == 0 else {
            return .failure(mapErrno(errno))
        }
        let stageFD = openat(source.parentFD, stageName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard stageFD >= 0 else {
            let err = errno
            _ = unlinkat(source.parentFD, stageName, AT_REMOVEDIR)
            return .failure(mapErrno(err))
        }
        var stageStat = stat()
        let isPrivate = fstat(stageFD, &stageStat) == 0
            && (stageStat.st_mode & S_IFMT) == S_IFDIR
            && stageStat.st_uid == geteuid()
            && (stageStat.st_mode & 0o077) == 0
        let entry = StagedEntry(
            stageFD: stageFD,
            stageName: stageName,
            device: stageStat.st_dev,
            name: source.leafName
        )
        guard isPrivate else {
            entry.closeAndRemoveStage(in: source.parentFD)
            return .failure(.permissionDenied)
        }
        return .success(entry)
    }

    func openStagingSource(
        path: String,
        rootPath: String,
        expectedIdentity: CareFileIdentity?,
        expectedRootIdentity: CareFileIdentity? = nil
    ) -> Result<StagingSource, CareDenialReason> {
        let source: StagingSource
        switch Self.openVerifiedParent(of: path, withinRoot: rootPath, expectedRootIdentity: expectedRootIdentity) {
        case let .success(opened): source = opened
        case let .failure(reason): return .failure(reason)
        }
        var leafStat = stat()
        guard fstatat(source.parentFD, source.leafName, &leafStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            let err = errno
            close(source.parentFD)
            return .failure(Self.mapErrno(err))
        }
        guard expectedIdentity == nil || Self.identity(of: leafStat) == expectedIdentity else {
            close(source.parentFD)
            return .failure(.disappeared)
        }
        return .success(source)
    }

    func stageEntry(
        _ source: StagingSource,
        verify: (Int32, String) -> CareDenialReason?
    ) -> Result<StagedEntry, CareFileMutationError> {
        if let rejection = Self.verifyDescriptorRemainsAtPath(
            source.parentFD,
            rootParts: source.rootParts,
            expectedParts: source.parentParts,
            expectedRootIdentity: source.expectedRootIdentity
        ) {
            return .failure(CareFileMutationError(rejection))
        }
        let entry: StagedEntry
        switch Self.openPrivateStage(for: source) {
        case let .success(opened): entry = opened
        case let .failure(reason): return .failure(CareFileMutationError(reason))
        }
        guard renameat(source.parentFD, source.leafName, entry.stageFD, entry.name) == 0 else {
            let err = errno
            entry.closeAndRemoveStage(in: source.parentFD)
            return .failure(CareFileMutationError(Self.mapErrno(err)))
        }
        guard let rejection = verify(entry.stageFD, entry.name) ?? Self.verifyStage(entry, of: source) else {
            return .success(entry)
        }
        let recoveryPath = restoreStagedEntry(entry, to: source)
        entry.closeAndRemoveStage(in: source.parentFD)
        return .failure(CareFileMutationError(rejection, recoveryPath: recoveryPath))
    }

    func restoreStagedEntry(_ entry: StagedEntry, to source: StagingSource) -> String? {
        onBeforeStageRestore?()
        if renameatx_np(entry.stageFD, entry.name, source.parentFD, source.leafName, UInt32(RENAME_EXCL)) == 0 {
            return nil
        }
        return Self.giveVisibleName(to: entry.name, of: entry, from: source.leafName, beside: source)
    }

    static func giveVisibleName(
        to stagedName: String,
        of entry: StagedEntry,
        from oldName: String,
        beside source: StagingSource
    ) -> String {
        for _ in 0 ..< 8 {
            let recoveryName = makeVisibleRecoveryName(for: oldName, suffix: String(UUID().uuidString.prefix(8)))
            if renameatx_np(entry.stageFD, stagedName, source.parentFD, recoveryName, UInt32(RENAME_EXCL)) == 0 {
                return pathForOpenDescriptor(source.parentFD)
                    .map { CarePathNormalizer.join($0, recoveryName) } ?? recoveryName
            }
        }
        return pathForOpenDescriptor(entry.stageFD).map { CarePathNormalizer.join($0, stagedName) } ?? stagedName
    }

    private static func verifyStage(_ entry: StagedEntry, of source: StagingSource) -> CareDenialReason? {
        verifyDescriptorRemainsAtPath(
            entry.stageFD,
            rootParts: source.rootParts,
            expectedParts: source.parentParts + [entry.stageName],
            expectedRootIdentity: source.expectedRootIdentity
        )
    }

    func stageAndTrash(
        _ source: StagingSource,
        expectedIdentity: CareFileIdentity?,
        item: CareTrashItem
    ) -> Result<URL, CareFileMutationError> {
        let entry: StagedEntry
        switch stageEntry(source, verify: { stageFD, name in
            Self.verifyStagedItem(in: stageFD, name: name, expectedIdentity: expectedIdentity, item: item)
        }) {
        case let .success(staged): entry = staged
        case let .failure(error): return .failure(error)
        }
        defer { entry.closeAndRemoveStage(in: source.parentFD) }
        switch moveToVerifiedTrash(entry, from: source) {
        case let .success(url):
            return .success(url)
        case let .failure(reason):
            let recoveryPath = restoreStagedEntry(entry, to: source)
            return .failure(CareFileMutationError(reason, recoveryPath: recoveryPath))
        }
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

    static func verifyStagedItem(
        in stageFD: Int32,
        name: String,
        expectedIdentity: CareFileIdentity?,
        item: CareTrashItem
    ) -> CareDenialReason? {
        var stagedStat = stat()
        guard fstatat(stageFD, name, &stagedStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return mapErrno(errno)
        }
        let mode = stagedStat.st_mode & S_IFMT
        guard mode != S_IFLNK else {
            return .symlink
        }
        guard (stagedStat.st_flags & restrictedFlagMask) == 0 else {
            return .systemProtected
        }
        guard expectedIdentity == nil || identity(of: stagedStat) == expectedIdentity else {
            return .disappeared
        }
        switch item {
        case .cleanupItem:
            return mode == S_IFREG || mode == S_IFDIR ? nil : .notRegularFile
        case let .appBundle(expectedBundleID):
            return mode == S_IFDIR
                ? verifyStagedBundle(in: stageFD, name: name, expectedBundleID: expectedBundleID)
                : .notAppBundle
        }
    }

    private static func verifyStagedBundle(
        in stageFD: Int32,
        name: String,
        expectedBundleID: String?
    ) -> CareDenialReason? {
        let contentsFD = openat(stageFD, "\(name)/Contents", O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard contentsFD >= 0 else {
            return .notAppBundle
        }
        defer { close(contentsFD) }
        let fallbackName = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        let metadata = readAppBundleMetadata(inContentsFD: contentsFD, fallbackName: fallbackName)
        guard metadata.isValidAppBundle else {
            return .notAppBundle
        }
        return expectedBundleID == nil || metadata.bundleID == expectedBundleID ? nil : .disappeared
    }

    private func moveToVerifiedTrash(
        _ entry: StagedEntry,
        from source: StagingSource
    ) -> Result<URL, CareDenialReason> {
        let trashFD: Int32
        let fallbackTrashPath: String
        switch openVerifiedTrashDirectory(forStageFD: entry.stageFD, stageDevice: entry.device) {
        case let .success(opened):
            trashFD = opened.fd
            fallbackTrashPath = opened.path
        case let .failure(reason):
            return .failure(reason)
        }
        defer { close(trashFD) }
        let trashPath = pathForDescriptor(trashFD) ?? fallbackTrashPath
        onBeforeTrashRename?()

        var candidate = entry.name
        for attempt in 0 ... 8 {
            if attempt > 0 {
                onBeforeTrashCollisionRetry?()
                candidate = Self.makeBoundedTrashCollisionName(
                    for: entry.name,
                    suffix: String(UUID().uuidString.prefix(8))
                )
            }
            if let rejection = Self.verifyStage(entry, of: source) {
                return .failure(rejection)
            }
            if renameatx_np(entry.stageFD, entry.name, trashFD, candidate, UInt32(RENAME_EXCL)) == 0 {
                return .success(URL(fileURLWithPath: CarePathNormalizer.join(trashPath, candidate)))
            }
            guard errno == EEXIST else {
                return .failure(Self.mapErrno(errno))
            }
        }
        return .failure(.removalFailed)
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
}
