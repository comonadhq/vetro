import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    private struct PendingFolder {
        let relativePath: String
        let identity: CareFileIdentity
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
            return CareDirectorySizeResult(bytes: UInt64(max(0, leafStat.st_size)), didHitTimeLimit: false)
        case S_IFDIR:
            let rootFD = openat(parentFD, leafName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard rootFD >= 0 else {
                return CareDirectorySizeResult(bytes: 0, didHitTimeLimit: false, hadReadError: true)
            }
            defer { close(rootFD) }
            return walkDirectorySize(
                rootFD: rootFD,
                rootIdentity: Self.identity(of: leafStat),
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
        rootIdentity: CareFileIdentity,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        var total: UInt64 = 0
        var hadReadError = false
        var pending = [PendingFolder(relativePath: ".", identity: rootIdentity)]
        while let folder = pending.popLast() {
            guard now() < deadline else {
                return CareDirectorySizeResult(bytes: total, didHitTimeLimit: true, hadReadError: hadReadError)
            }
            guard let folderFD = Self.openUnchangedFolder(folder, below: rootFD) else {
                hadReadError = true
                continue
            }
            defer { close(folderFD) }
            let result = forEachEntry(in: folderFD, deadline: deadline, now: now) { name in
                var childStat = stat()
                guard fstatat(folderFD, name, &childStat, AT_SYMLINK_NOFOLLOW) == 0 else {
                    hadReadError = true
                    return
                }
                let mode = childStat.st_mode & S_IFMT
                if mode == S_IFREG {
                    let (sum, overflow) = total.addingReportingOverflow(UInt64(max(0, childStat.st_size)))
                    total = overflow ? UInt64.max : sum
                } else if mode == S_IFDIR {
                    pending.append(PendingFolder(
                        relativePath: "\(folder.relativePath)/\(name)",
                        identity: Self.identity(of: childStat)
                    ))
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
