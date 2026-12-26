import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    func forEachLargeFile(
        below rootPath: String,
        atLeast minimumBytes: UInt64,
        within limit: CareWalkLimit,
        enter: ([String]) -> Bool,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        let rootFD: Int32
        switch Self.openDirectoryNoFollow(at: rootPath) {
        case let .success(opened): rootFD = opened
        case let .failure(reason): return .failure(reason)
        }
        defer { close(rootFD) }
        var rootStat = stat()
        guard fstat(rootFD, &rootStat) == 0 else {
            return .failure(Self.mapErrno(errno))
        }
        var folders: [[String]] = [[]]
        var next = 0
        while next < folders.count {
            guard limit.now() < limit.deadline else {
                return .success(true)
            }
            let folder = folders[next]
            next += 1
            let folderFD = openat(
                rootFD,
                folder.isEmpty ? "." : folder.joined(separator: "/"),
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY
            )
            guard folderFD >= 0 else {
                continue
            }
            defer { close(folderFD) }
            let listing = forEachEntry(in: folderFD, deadline: limit.deadline, now: limit.now) { name in
                var entryStat = stat()
                guard fstatat(folderFD, name, &entryStat, AT_SYMLINK_NOFOLLOW) == 0,
                      entryStat.st_dev == rootStat.st_dev,
                      entryStat.st_flags & UInt32(SF_DATALESS) == 0
                else {
                    return
                }
                let parts = folder + [name]
                switch entryStat.st_mode & S_IFMT {
                case S_IFDIR where enter(parts):
                    folders.append(parts)
                case S_IFREG where Self.allocatedBytes(of: entryStat) >= minimumBytes:
                    visit(parts.reduce(rootPath, CarePathNormalizer.join))
                default:
                    break
                }
            }
            if case .success(true) = listing {
                return .success(true)
            }
        }
        return .success(false)
    }
}
