import CoreProtocol
import Darwin
import Foundation

private struct DirectorySizeTally {
    var hadReadError = false
    private var holdsProgram = false
    private var bytes: UInt64 = 0
    private var allocatedBytes: UInt64 = 0
    private var newestSeconds = 0
    private var openLinks: [UInt64: nlink_t] = [:]

    mutating func note(_ childStat: stat, name: String, in folderFD: Int32, isInProgramFolder: Bool) {
        newestSeconds = max(newestSeconds, childStat.st_mtimespec.tv_sec)
        guard childStat.st_mode & S_IFMT == S_IFREG else {
            return
        }
        holdsProgram = holdsProgram
            || CareFiles.isProgram(childStat, name: name, in: folderFD, isInProgramFolder: isInProgramFolder)
        bytes = bytes.saturatingAdd(UInt64(max(0, childStat.st_size)))
        if isLastLink(childStat) {
            let freedBytes = CareFiles.freedBytes(byRemoving: name, childStat, in: folderFD)
            allocatedBytes = allocatedBytes.saturatingAdd(freedBytes)
        }
    }

    func result(didHitTimeLimit: Bool) -> CareDirectorySizeResult {
        CareDirectorySizeResult(
            bytes: bytes,
            allocatedBytes: allocatedBytes,
            newestChange: Date(timeIntervalSince1970: TimeInterval(newestSeconds)),
            holdsProgram: holdsProgram,
            didHitTimeLimit: didHitTimeLimit,
            hadReadError: hadReadError
        )
    }

    private mutating func isLastLink(_ childStat: stat) -> Bool {
        guard childStat.st_nlink > 1 else {
            return true
        }
        let left = (openLinks[childStat.st_ino] ?? childStat.st_nlink) - 1
        openLinks[childStat.st_ino] = left
        return left == 0
    }
}

extension CareFiles {
    private struct PendingFolder {
        let relativePath: String
        let identity: CareFileIdentity
        let isInProgramFolder: Bool
    }

    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        guard now() < deadline else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: true)
        }
        guard let parts = CarePathNormalizer.components(of: path),
              let leafName = parts.last,
              case let .success(parentFD) = Self.openDirectoryNoFollow(components: Array(parts.dropLast()))
        else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false, hadReadError: true)
        }
        defer { close(parentFD) }
        var leafStat = stat()
        guard fstatat(parentFD, leafName, &leafStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false, hadReadError: true)
        }
        switch leafStat.st_mode & S_IFMT {
        case S_IFREG:
            var tally = DirectorySizeTally()
            tally.note(leafStat, name: leafName, in: parentFD, isInProgramFolder: false)
            return tally.result(didHitTimeLimit: false)
        case S_IFDIR:
            let rootFD = openat(parentFD, leafName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard rootFD >= 0 else {
                return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false, hadReadError: true)
            }
            defer { close(rootFD) }
            return walkDirectorySize(
                rootFD: rootFD,
                root: PendingFolder(
                    relativePath: ".",
                    identity: Self.identity(of: leafStat),
                    isInProgramFolder: Self.isProgramFolder(leafName)
                ),
                deadline: deadline,
                now: now
            )
        default:
            return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false)
        }
    }

    static func identity(of fileStat: stat) -> CareFileIdentity {
        CareFileIdentity(device: UInt64(fileStat.st_dev), inode: UInt64(fileStat.st_ino))
    }

    private func walkDirectorySize(
        rootFD: Int32,
        root: PendingFolder,
        deadline: ContinuousClock.Instant,
        now: () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        var tally = DirectorySizeTally()
        var pending = [root]
        while let folder = pending.popLast() {
            guard now() < deadline else {
                return tally.result(didHitTimeLimit: true)
            }
            guard let folderFD = Self.openUnchangedFolder(folder, below: rootFD) else {
                tally.hadReadError = true
                continue
            }
            defer { close(folderFD) }
            let listing = forEachEntry(in: folderFD, deadline: deadline, now: now) { name in
                var childStat = stat()
                guard fstatat(folderFD, name, &childStat, AT_SYMLINK_NOFOLLOW) == 0 else {
                    tally.hadReadError = true
                    return
                }
                tally.note(childStat, name: name, in: folderFD, isInProgramFolder: folder.isInProgramFolder)
                if childStat.st_mode & S_IFMT == S_IFDIR, UInt64(childStat.st_dev) == root.identity.device {
                    pending.append(PendingFolder(
                        relativePath: "\(folder.relativePath)/\(name)",
                        identity: Self.identity(of: childStat),
                        isInProgramFolder: folder.isInProgramFolder || Self.isProgramFolder(name)
                    ))
                }
            }
            switch listing {
            case .success(true): return tally.result(didHitTimeLimit: true)
            case .success(false): break
            case .failure: tally.hadReadError = true
            }
        }
        return tally.result(didHitTimeLimit: false)
    }

    private static func openUnchangedFolder(_ folder: PendingFolder, below rootFD: Int32) -> Int32? {
        let folderFD = openat(rootFD, folder.relativePath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard folderFD >= 0 else {
            return nil
        }
        var folderStat = stat()
        guard fstat(folderFD, &folderStat) == 0, identity(of: folderStat) == folder.identity else {
            close(folderFD)
            return nil
        }
        return folderFD
    }
}
