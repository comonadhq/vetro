import CoreProtocol
import Darwin
import Foundation

struct CareFiles: CareFilePort {
    static let restrictedFlagMask: UInt32 = 0x0008_0000 | UInt32(SF_IMMUTABLE) | UInt32(UF_IMMUTABLE)
    static let maxInfoPlistBytes = 1_048_576

    private let trashDirectoryOverride: URL?
    private let homeDirectoryPath: String
    private let volumeMountPathForDescriptor: @Sendable (Int32) -> String?
    private let onBeforeRemoveUnlink: (@Sendable () -> Void)?
    private let onBeforeTrashStage: (@Sendable () -> Void)?
    let onBeforeTrashRename: (@Sendable () -> Void)?
    let onBeforeStageRestore: (@Sendable () -> Void)?
    private let readDirectoryEntry: @Sendable (UnsafeMutablePointer<DIR>) -> UnsafeMutablePointer<dirent>?

    init(
        trashDirectoryOverride: URL? = nil,
        homeDirectoryPath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        volumeMountPathForDescriptor: @escaping @Sendable (Int32) -> String? = CareFiles.mountPath(forOpenDescriptor:),
        onBeforeRemoveUnlink: (@Sendable () -> Void)? = nil,
        onBeforeTrashStage: (@Sendable () -> Void)? = nil,
        onBeforeTrashRename: (@Sendable () -> Void)? = nil,
        onBeforeStageRestore: (@Sendable () -> Void)? = nil,
        readDirectoryEntry: @escaping @Sendable (UnsafeMutablePointer<DIR>) -> UnsafeMutablePointer<dirent>? = {
            readdir($0)
        }
    ) {
        self.trashDirectoryOverride = trashDirectoryOverride
        self.homeDirectoryPath = homeDirectoryPath
        self.volumeMountPathForDescriptor = volumeMountPathForDescriptor
        self.onBeforeRemoveUnlink = onBeforeRemoveUnlink
        self.onBeforeTrashStage = onBeforeTrashStage
        self.onBeforeTrashRename = onBeforeTrashRename
        self.onBeforeStageRestore = onBeforeStageRestore
        self.readDirectoryEntry = readDirectoryEntry
    }

    static func canonicalRealPath(_ path: String) -> String {
        resolveRealPath(of: path) ?? URL(fileURLWithPath: path).standardizedFileURL.path
    }

    static func verifiedDirectoryIdentity(at path: String) -> CareFileIdentity? {
        guard case let .success(dirFD) = openDirectoryNoFollow(at: path) else {
            return nil
        }
        defer { close(dirFD) }
        var dirStat = stat()
        guard fstat(dirFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR
        else {
            return nil
        }
        return CareFileIdentity(device: UInt64(dirStat.st_dev), inode: UInt64(dirStat.st_ino))
    }

    func forEachDirectoryEntry(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        guard now() < deadline else {
            return .success(true)
        }
        let dirFD: Int32
        switch Self.openDirectoryNoFollow(at: path) {
        case let .success(opened):
            dirFD = opened
        case let .failure(reason):
            return .failure(reason)
        }
        guard let dir = fdopendir(dirFD) else {
            let err = errno
            close(dirFD)
            return .failure(Self.mapErrno(err))
        }
        defer { closedir(dir) }

        while true {
            errno = 0
            guard let entryPtr = readDirectoryEntry(dir) else {
                let err = errno
                if err != 0 {
                    return .failure(Self.mapErrno(err))
                }
                return .success(false)
            }
            if now() >= deadline {
                return .success(true)
            }
            let name = withUnsafePointer(to: entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { cStr in
                    String(cString: cStr)
                }
            }
            if name == "." || name == ".." {
                continue
            }
            visit(name)
        }
    }

    func attributes(at path: String, withinRoot rootPath: String?) -> Result<CareFileAttributes, CareDenialReason> {
        guard let targetParts = CarePathNormalizer.components(of: path),
              let leafName = targetParts.last
        else {
            return .failure(.outsideAllowlist)
        }
        let parentFD: Int32
        if let rootPath {
            guard let rootParts = CarePathNormalizer.components(of: rootPath),
                  CarePathNormalizer.isExactStrictDescendant(targetParts, of: rootParts)
            else {
                return .failure(.outsideAllowlist)
            }
            let relativeParent = Array(targetParts[rootParts.count ..< (targetParts.count - 1)])
            switch Self.openVerifiedDescendantDirectory(rootComponents: rootParts, relativeComponents: relativeParent) {
            case let .success(opened):
                parentFD = opened
            case let .failure(reason):
                return .failure(reason)
            }
        } else {
            switch Self.openDirectoryNoFollow(components: Array(targetParts.dropLast())) {
            case let .success(opened):
                parentFD = opened
            case let .failure(reason):
                return .failure(reason)
            }
        }
        defer { close(parentFD) }
        return Self.readAttributes(in: parentFD, leafName: leafName, candidatePath: path)
    }

    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        guard now() < deadline else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: true)
        }
        var rootStat = stat()
        guard lstat(path, &rootStat) == 0 else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false, hadReadError: true)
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

    func readAppBundleMetadata(
        at bundlePath: String,
        deadline: ContinuousClock.Instant? = nil,
        now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) -> CareAppBundleMetadata {
        let fallbackName = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
        if let deadline, now() >= deadline {
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: true
            )
        }
        guard let bundleParts = CarePathNormalizer.components(of: bundlePath),
              case let .success(contentsFD) = Self.openDirectoryNoFollow(components: bundleParts + ["Contents"])
        else {
            let timedOut = deadline.map { now() >= $0 } ?? false
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: timedOut
            )
        }
        defer { close(contentsFD) }
        return Self.readAppBundleMetadata(
            inContentsFD: contentsFD,
            fallbackName: fallbackName,
            deadline: deadline,
            now: now
        )
    }

    func remove(
        at path: String,
        withinRoot rootPath: String,
        expectedIdentity: CareFileIdentity? = nil
    ) -> Result<Void, CareFileMutationError> {
        guard let rootParts = CarePathNormalizer.components(of: rootPath),
              let targetParts = CarePathNormalizer.components(of: path),
              CarePathNormalizer.isExactStrictDescendant(targetParts, of: rootParts),
              let leafName = targetParts.last
        else {
            return .failure(CareFileMutationError(.outsideAllowlist))
        }
        let parentFD: Int32
        switch Self.openDirectoryNoFollow(components: Array(targetParts.dropLast())) {
        case let .success(opened):
            parentFD = opened
        case let .failure(reason):
            return .failure(CareFileMutationError(reason))
        }
        defer { close(parentFD) }

        var leafStat = stat()
        guard fstatat(parentFD, leafName, &leafStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        let leafMode = leafStat.st_mode & S_IFMT
        if leafMode == S_IFLNK {
            return .failure(CareFileMutationError(.symlink))
        }
        guard leafMode == S_IFREG else {
            return .failure(CareFileMutationError(.notRegularFile))
        }
        guard (leafStat.st_flags & Self.restrictedFlagMask) == 0 else {
            return .failure(CareFileMutationError(.systemProtected))
        }
        if let expectedIdentity {
            let liveIdentity = CareFileIdentity(device: UInt64(leafStat.st_dev), inode: UInt64(leafStat.st_ino))
            guard liveIdentity == expectedIdentity else {
                return .failure(CareFileMutationError(.disappeared))
            }
        }
        onBeforeRemoveUnlink?()
        return stageAndRemoveRegularFile(
            in: parentFD,
            leafName: leafName,
            expectedIdentity: expectedIdentity
        )
    }

    func trash(
        at path: String,
        expectedIdentity: CareFileIdentity? = nil,
        withinRoot rootPath: String? = nil,
        expectedRootIdentity: CareFileIdentity? = nil,
        expectedBundleID: String? = nil
    ) -> Result<URL, CareFileMutationError> {
        let parentFD: Int32
        let bundleName: String
        switch Self.openVerifiedTrashParent(
            path: path,
            withinRoot: rootPath,
            expectedRootIdentity: expectedRootIdentity
        ) {
        case let .success(opened):
            parentFD = opened.parentFD
            bundleName = opened.bundleName
        case let .failure(reason):
            return .failure(CareFileMutationError(reason))
        }
        defer { close(parentFD) }

        var initialStat = stat()
        guard fstatat(parentFD, bundleName, &initialStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .failure(CareFileMutationError(Self.mapErrno(errno)))
        }
        if let expectedIdentity {
            let liveID = CareFileIdentity(device: UInt64(initialStat.st_dev), inode: UInt64(initialStat.st_ino))
            guard liveID == expectedIdentity else {
                return .failure(CareFileMutationError(.disappeared))
            }
        }
        onBeforeTrashStage?()
        return stageAndTrashAppBundle(
            in: parentFD,
            bundleName: bundleName,
            expectedIdentity: expectedIdentity,
            expectedBundleID: expectedBundleID
        )
    }

    func openVerifiedTrashDirectory(forStageFD stageFD: Int32, stageDevice: dev_t) -> Result<Int32, CareDenialReason> {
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
            )
        }
        return Self.openVerifiedTrashDirectory(
            forStageFD: stageFD,
            stageDevice: stageDevice,
            homeDirectoryPath: homeDirectoryPath,
            uid: uid,
            mountPathProvider: volumeMountPathForDescriptor
        )
    }
}

extension CareFiles {
    static func readAppBundleMetadata(
        inContentsFD contentsFD: Int32,
        fallbackName: String,
        deadline: ContinuousClock.Instant? = nil,
        now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) -> CareAppBundleMetadata {
        let data: Data
        switch readBoundedInfoPlist(inContentsFD: contentsFD, deadline: deadline, now: now) {
        case let .success(readData):
            data = readData
        case let .failure(reason):
            let timedOut = reason == .walkTimedOut || (deadline.map { now() >= $0 } ?? false)
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: timedOut
            )
        }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            let timedOut = deadline.map { now() >= $0 } ?? false
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: timedOut
            )
        }
        if let deadline, now() >= deadline {
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: true
            )
        }
        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (trimmedName?.isEmpty == false ? trimmedName : nil) ?? fallbackName
        let rawBundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = rawBundleID?.isEmpty == false ? rawBundleID : nil
        let packageType = (plist["CFBundlePackageType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let executable = plist["CFBundleExecutable"] as? String
        let hasValidPackageType = packageType == nil || packageType == "APPL"
        let hasValidExecutable = hasRegularExecutable(named: executable, inContentsFD: contentsFD)
        if let deadline, now() >= deadline {
            return CareAppBundleMetadata(
                name: fallbackName,
                bundleID: nil,
                isValidAppBundle: false,
                didHitTimeLimit: true
            )
        }
        let isValidAppBundle = bundleID != nil && hasValidPackageType && hasValidExecutable
        return CareAppBundleMetadata(name: resolvedName, bundleID: bundleID, isValidAppBundle: isValidAppBundle)
    }

    static func hasRegularExecutable(named executable: String?, inContentsFD contentsFD: Int32) -> Bool {
        guard let executable,
              !executable.isEmpty,
              executable != ".",
              executable != "..",
              !executable.contains("/"),
              !executable.utf8.contains(0)
        else {
            return false
        }
        let macOSFD = openat(contentsFD, "MacOS", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard macOSFD >= 0 else {
            return false
        }
        defer { close(macOSFD) }
        var execStat = stat()
        guard fstatat(macOSFD, executable, &execStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return false
        }
        let isRegular = (execStat.st_mode & S_IFMT) == S_IFREG
        let isExecutable = (execStat.st_mode & 0o111) != 0
        return isRegular && isExecutable
    }

    static func readBoundedInfoPlist(
        inContentsFD contentsFD: Int32,
        deadline: ContinuousClock.Instant? = nil,
        now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) -> Result<Data, CareDenialReason> {
        if let deadline, now() >= deadline {
            return .failure(.walkTimedOut)
        }
        let plistFD = openat(contentsFD, "Info.plist", O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard plistFD >= 0 else {
            return .failure(.notAppBundle)
        }
        defer { close(plistFD) }

        var plistStat = stat()
        guard fstat(plistFD, &plistStat) == 0,
              (plistStat.st_mode & S_IFMT) == S_IFREG,
              plistStat.st_size > 0,
              plistStat.st_size <= maxInfoPlistBytes
        else {
            return .failure(.notAppBundle)
        }
        let expectedSize = Int(plistStat.st_size)
        var buffer = Data(count: expectedSize)
        var totalRead = 0
        let readFailure: CareDenialReason? = buffer.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else {
                return .notAppBundle
            }
            while totalRead < expectedSize {
                if let deadline, now() >= deadline {
                    return .walkTimedOut
                }
                let readCount = Darwin.read(plistFD, base.advanced(by: totalRead), expectedSize - totalRead)
                if readCount < 0 {
                    if errno == EINTR {
                        continue
                    }
                    return .notAppBundle
                }
                if readCount == 0 {
                    break
                }
                totalRead += readCount
            }
            return totalRead > 0 ? nil : .notAppBundle
        }
        if let readFailure {
            return .failure(readFailure)
        }
        return .success(buffer.prefix(totalRead))
    }

    func walkDirectorySize(
        rootPath: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        var total: UInt64 = 0
        var hadReadError = false
        var stack: [String] = [rootPath]
        while let current = stack.popLast() {
            if now() >= deadline {
                return CareDirectorySizeResult(bytes: total, didHitTimeLimit: true, hadReadError: hadReadError)
            }
            let result = forEachDirectoryEntry(at: current, deadline: deadline, now: now) { child in
                let childPath = CarePathNormalizer.join(current, child)
                var childStat = stat()
                guard lstat(childPath, &childStat) == 0 else {
                    hadReadError = true
                    return
                }
                let mode = childStat.st_mode & S_IFMT
                if mode == S_IFREG {
                    let (sum, overflow) = total.addingReportingOverflow(UInt64(max(0, childStat.st_size)))
                    total = overflow ? UInt64.max : sum
                } else if mode == S_IFDIR {
                    stack.append(childPath)
                }
            }
            switch result {
            case .success(true):
                return CareDirectorySizeResult(bytes: total, didHitTimeLimit: true, hadReadError: hadReadError)
            case .success(false):
                break
            case .failure:
                hadReadError = true
            }
        }
        return CareDirectorySizeResult(bytes: total, didHitTimeLimit: false, hadReadError: hadReadError)
    }
}
