import CoreProtocol
import Darwin
import Foundation

struct CareTreeRemoval: Equatable, Sendable {
    let removedBytes: UInt64
    let refusal: CareDenialReason?
    let recoveryPaths: [String]

    init(removedBytes: UInt64 = 0, refusal: CareDenialReason? = nil, recoveryPaths: [String] = []) {
        self.removedBytes = removedBytes
        self.refusal = refusal
        self.recoveryPaths = recoveryPaths
    }
}

typealias CareStepGate = (() -> Void) -> Bool

private struct StagedTree {
    static let longestPath = 768

    let folderFD: Int32
    let name: String
}

private struct ShortenedFolder {
    let shortName: String
    let oldPath: String
}

private struct TreeRemovalTally {
    let device: dev_t
    var shortenedFolders: [ShortenedFolder] = []
    var bytes: UInt64 = 0
    var refusal: CareDenialReason?
    var isInterrupted = false

    mutating func add(_ freedBytes: UInt64) {
        bytes = bytes.saturatingAdd(freedBytes)
    }

    mutating func note(_ reason: CareDenialReason) {
        refusal = refusal ?? reason
    }
}

extension CareFiles {
    static let unlinksPerStep = 64

    static func allocatedBytes(of fileStat: stat) -> UInt64 {
        UInt64(max(0, fileStat.st_blocks)) * 512
    }

    static func freedBytes(byRemoving name: String, _ fileStat: stat, in folderFD: Int32) -> UInt64 {
        let allocated = allocatedBytes(of: fileStat)
        let flags = extendedAttribute(ATTR_CMNEXT_EXT_FLAGS, of: name, in: folderFD) ?? 0
        guard allocated > 0, flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0 else {
            return allocated
        }
        return min(allocated, extendedAttribute(ATTR_CMNEXT_PRIVATESIZE, of: name, in: folderFD) ?? allocated)
    }

    private static func extendedAttribute(_ attribute: Int32, of name: String, in folderFD: Int32) -> UInt64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(attribute)
        var reply = (UInt32(0), UInt32(0), UInt32(0), UInt32(0))
        let options = UInt(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)
        let status = withUnsafeMutableBytes(of: &reply) { buffer in
            getattrlistat(folderFD, name, &request, buffer.baseAddress, buffer.count, options)
        }
        guard status == 0 else {
            return nil
        }
        return withUnsafeBytes(of: reply) { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    }

    func removeTree(
        at path: String,
        withinRoot rootPath: String,
        expectedIdentity: CareFileIdentity,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> CareTreeRemoval {
        let source: StagingSource
        switch openStagingSource(path: path, rootPath: rootPath, expectedIdentity: expectedIdentity) {
        case let .success(opened): source = opened
        case let .failure(reason): return CareTreeRemoval(refusal: reason)
        }
        defer { close(source.parentFD) }
        onBeforeRemoveStage?()

        var staged: Result<StagedEntry, CareFileMutationError> = .failure(CareFileMutationError(.interrupted))
        guard inStep({
            staged = stageEntry(source) { stageFD, name in
                Self.verifyStagedCleanupItem(in: stageFD, name: name, expectedIdentity: expectedIdentity)
            }
        }) else {
            return CareTreeRemoval(refusal: .interrupted)
        }
        switch staged {
        case let .failure(error):
            return CareTreeRemoval(refusal: error.reason, recoveryPaths: error.recoveryPaths)
        case let .success(entry):
            defer { entry.closeAndRemoveStage(in: source.parentFD) }
            var tally = TreeRemovalTally(device: entry.device)
            removeStagedEntry(entry, tally: &tally, inStep: inStep, freed: freed)
            guard let refusal = tally.isInterrupted ? .interrupted : tally.refusal else {
                return CareTreeRemoval(removedBytes: tally.bytes)
            }
            let recoveryPaths = restoreRest(of: entry, tally: &tally, to: source)
            return CareTreeRemoval(removedBytes: tally.bytes, refusal: refusal, recoveryPaths: recoveryPaths)
        }
    }

    private func restoreRest(
        of entry: StagedEntry,
        tally: inout TreeRemovalTally,
        to source: StagingSource
    ) -> [String] {
        var recoveryPaths: [String] = []
        while let folder = tally.shortenedFolders.popLast() {
            if !Self.moveBack(folder, in: entry.stageFD) {
                let name = folder.oldPath.split(separator: "/").last.map(String.init) ?? folder.shortName
                recoveryPaths.append(Self.giveVisibleName(to: folder.shortName, of: entry, from: name, beside: source))
            }
        }
        var entryStat = stat()
        if fstatat(entry.stageFD, entry.name, &entryStat, AT_SYMLINK_NOFOLLOW) == 0,
           let recoveryPath = restoreStagedEntry(entry, to: source) {
            recoveryPaths.append(recoveryPath)
        }
        return recoveryPaths
    }

    private static func moveBack(_ folder: ShortenedFolder, in stageFD: Int32) -> Bool {
        renameatx_np(stageFD, folder.shortName, stageFD, folder.oldPath, UInt32(RENAME_EXCL)) == 0
    }

    private func removeStagedEntry(
        _ entry: StagedEntry,
        tally: inout TreeRemovalTally,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) {
        var entryStat = stat()
        guard fstatat(entry.stageFD, entry.name, &entryStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            tally.note(Self.mapErrno(errno))
            return
        }
        guard entryStat.st_mode & S_IFMT == S_IFDIR else {
            unlinkEach([entry.name], in: entry.stageFD, tally: &tally, inStep: inStep, freed: freed)
            return
        }
        let tree = StagedTree(folderFD: entry.stageFD, name: entry.name)
        removeFolders(of: tree, tally: &tally, inStep: inStep, freed: freed)
    }

    private func removeFolders(
        of tree: StagedTree,
        tally: inout TreeRemovalTally,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) {
        var pending: [(path: String, isEmptied: Bool)] = [(tree.name, false)]
        var shortNames = 0
        while let folder = pending.popLast(), !tally.isInterrupted {
            if folder.isEmptied {
                removeEmptiedFolder(folder.path, of: tree, tally: &tally, inStep: inStep)
                continue
            }
            pending.append((folder.path, true))
            for name in emptyFolder(folder.path, of: tree, tally: &tally, inStep: inStep, freed: freed) {
                let path = "\(folder.path)/\(name)"
                guard path.utf8.count > StagedTree.longestPath else {
                    pending.append((path, false))
                    continue
                }
                shortNames += 1
                let shortName = "vetro-folder-\(shortNames)"
                tally.isInterrupted = !inStep {
                    if renameatx_np(tree.folderFD, path, tree.folderFD, shortName, UInt32(RENAME_EXCL)) == 0 {
                        pending.append((shortName, false))
                        tally.shortenedFolders.append(ShortenedFolder(shortName: shortName, oldPath: path))
                    } else {
                        tally.note(Self.mapErrno(errno))
                    }
                } || tally.isInterrupted
            }
        }
    }

    private func removeEmptiedFolder(
        _ path: String,
        of tree: StagedTree,
        tally: inout TreeRemovalTally,
        inStep: CareStepGate
    ) {
        var isGone = false
        let didRun = inStep {
            isGone = unlinkat(tree.folderFD, path, AT_REMOVEDIR | AT_SYMLINK_NOFOLLOW_ANY) == 0
            if !isGone {
                tally.note(Self.mapErrno(errno))
            }
        }
        tally.isInterrupted = !didRun
        guard didRun, let index = tally.shortenedFolders.lastIndex(where: { $0.shortName == path }) else {
            return
        }
        let folder = tally.shortenedFolders[index]
        if isGone || Self.moveBack(folder, in: tree.folderFD) {
            tally.shortenedFolders.remove(at: index)
        }
    }

    private func emptyFolder(
        _ path: String,
        of tree: StagedTree,
        tally: inout TreeRemovalTally,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> [String] {
        let folderFD = openat(tree.folderFD, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard folderFD >= 0 else {
            tally.note(Self.mapErrno(errno))
            return []
        }
        defer { close(folderFD) }
        var folderStat = stat()
        guard fstat(folderFD, &folderStat) == 0, folderStat.st_dev == tally.device else {
            tally.note(.systemProtected)
            return []
        }
        if folderStat.st_mode & S_IRWXU != S_IRWXU, folderStat.st_uid == geteuid() {
            _ = fchmod(folderFD, folderStat.st_mode | S_IRWXU)
        }
        var names: [String] = []
        let listing = forEachEntry(in: folderFD) { names.append($0) }
        if case let .failure(reason) = listing {
            tally.note(reason)
        }
        return unlinkEach(names, in: folderFD, tally: &tally, inStep: inStep, freed: freed)
    }

    @discardableResult
    private func unlinkEach(
        _ names: [String],
        in folderFD: Int32,
        tally: inout TreeRemovalTally,
        inStep: CareStepGate,
        freed: (UInt64) -> Void
    ) -> [String] {
        var folders: [String] = []
        var start = names.startIndex
        while start < names.endIndex, !tally.isInterrupted {
            let end = min(start + Self.unlinksPerStep, names.endIndex)
            let didRun = inStep {
                folders += names[start ..< end].filter { name in
                    Self.unlinkOrDefer(name, in: folderFD, tally: &tally)
                }
            }
            tally.isInterrupted = !didRun
            start = end
            freed(tally.bytes)
        }
        return folders
    }

    private static func unlinkOrDefer(
        _ name: String,
        in folderFD: Int32,
        tally: inout TreeRemovalTally
    ) -> Bool {
        var childStat = stat()
        guard fstatat(folderFD, name, &childStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno != ENOENT {
                tally.note(mapErrno(errno))
            }
            return false
        }
        guard childStat.st_dev == tally.device else {
            tally.note(.systemProtected)
            return false
        }
        if childStat.st_mode & S_IFMT == S_IFDIR {
            return true
        }
        let freed = childStat.st_nlink == 1 ? freedBytes(byRemoving: name, childStat, in: folderFD) : 0
        guard unlinkat(folderFD, name, 0) == 0 else {
            tally.note(mapErrno(errno))
            return false
        }
        tally.add(freed)
        return false
    }

    private static func verifyStagedCleanupItem(
        in stageFD: Int32,
        name: String,
        expectedIdentity: CareFileIdentity
    ) -> CareDenialReason? {
        var stagedStat = stat()
        guard fstatat(stageFD, name, &stagedStat, AT_SYMLINK_NOFOLLOW) == 0 else {
            return mapErrno(errno)
        }
        guard stagedStat.st_mode & S_IFMT != S_IFLNK else {
            return .symlink
        }
        guard stagedStat.st_flags & restrictedFlagMask == 0 else {
            return .systemProtected
        }
        return identity(of: stagedStat) == expectedIdentity ? nil : .disappeared
    }
}
