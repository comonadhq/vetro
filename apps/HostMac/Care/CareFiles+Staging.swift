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
}
