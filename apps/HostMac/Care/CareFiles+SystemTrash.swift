import CoreProtocol
import Darwin
import Foundation

extension CareFiles {
    static let systemTrash: @Sendable (URL) throws -> URL = { item in
        var place: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &place)
        guard let moved = place as URL? else {
            throw CocoaError(.fileNoSuchFile)
        }
        return moved
    }

    func trashFromItsPlace(
        _ source: StagingSource,
        expectedIdentity: CareFileIdentity?
    ) -> Result<URL, CareFileMutationError> {
        onBeforeTrashRename?()
        if let refusal = refusalBeforeTrash(of: source, expectedIdentity: expectedIdentity) {
            return .failure(CareFileMutationError(refusal))
        }
        let oldPath = "/" + (source.parentParts + [source.leafName]).joined(separator: "/")
        let moved: URL
        do {
            moved = try moveToTrash(URL(fileURLWithPath: oldPath))
        } catch {
            return .failure(CareFileMutationError(Self.mapCocoaError(error as NSError)))
        }
        guard Self.identity(atPath: moved.path) == expectedIdentity else {
            let recoveryPath = Self.moveBack(moved.path, to: oldPath, name: source.leafName)
            return .failure(CareFileMutationError(.disappeared, recoveryPath: recoveryPath))
        }
        return .success(moved)
    }

    private func refusalBeforeTrash(
        of source: StagingSource,
        expectedIdentity: CareFileIdentity?
    ) -> CareDenialReason? {
        var parentStat = stat()
        guard expectedIdentity != nil, fstat(source.parentFD, &parentStat) == 0 else {
            return .disappeared
        }
        switch openVerifiedTrashDirectory(forStageFD: source.parentFD, stageDevice: parentStat.st_dev) {
        case let .success(trash): close(trash.fd)
        case let .failure(reason): return reason
        }
        return Self.verifyDescriptorRemainsAtPath(
            source.parentFD,
            rootParts: source.rootParts,
            expectedParts: source.parentParts,
            expectedRootIdentity: source.expectedRootIdentity
        ) ?? Self.verifyStagedItem(
            in: source.parentFD,
            name: source.leafName,
            expectedIdentity: expectedIdentity,
            item: .cleanupItem
        )
    }

    private static func identity(atPath path: String) -> CareFileIdentity? {
        var fileStat = stat()
        return lstat(path, &fileStat) == 0 ? identity(of: fileStat) : nil
    }

    private static func moveBack(_ trashPath: String, to oldPath: String, name: String) -> String? {
        if renamex_np(trashPath, oldPath, UInt32(RENAME_EXCL)) == 0 {
            return nil
        }
        let visibleName = makeVisibleRecoveryName(for: name, suffix: String(UUID().uuidString.prefix(8)))
        let visiblePath = String(oldPath.dropLast(name.count)) + visibleName
        return renamex_np(trashPath, visiblePath, UInt32(RENAME_EXCL)) == 0 ? visiblePath : trashPath
    }
}
