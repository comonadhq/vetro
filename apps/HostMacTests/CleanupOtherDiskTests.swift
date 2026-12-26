import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup Other Disk")
struct CleanupOtherDiskTests: CleanupScanReading {
    private struct MountedFiles: ForwardingCareFiles {
        let files: CareFiles
        let mountPaths: [String]

        func attributes(
            at path: String,
            withinRoot rootPath: String?
        ) -> Result<CareFileAttributes, CareDenialReason> {
            files.attributes(at: path, withinRoot: rootPath).map { read in
                guard mountPaths.contains(path) else {
                    return read
                }
                return CareFileAttributes(
                    candidatePath: read.candidatePath,
                    resolvedPath: read.resolvedPath,
                    identity: CareFileIdentity(device: read.identity.device + 1, inode: read.identity.inode),
                    sizeBytes: read.sizeBytes,
                    isRegularFile: read.isRegularFile,
                    isDirectory: read.isDirectory,
                    isSymlink: read.isSymlink,
                    hasSymlinkAncestor: read.hasSymlinkAncestor,
                    isRestricted: read.isRestricted,
                    isWritable: read.isWritable,
                    isParentWritable: read.isParentWritable,
                    isOnlyInCloud: read.isOnlyInCloud,
                    changedAt: read.changedAt
                )
            }
        }
    }

    @Test(
        "An item on a different disk stays, in each group, at the scan and at the removal [control:clean-other-disk]",
        arguments: CleanupGroupKind.allCases
    )
    func otherDiskStaysOut(kind: CleanupGroupKind) throws {
        let fixture = try CleanMacFixture()
        let found = targets(of: kind, in: fixture)
        #expect(!found.isEmpty)
        let scanner = fixture.scanner(files: MountedFiles(files: fixture.files, mountPaths: found.map(\.path)))

        #expect(try findings(of: kind, in: scan(scanner)).items.isEmpty)
        for target in found {
            let end = CleanupRemover(scanner: scanner).remove(target, inStep: Self.runs)
            #expect(end == .kept(.outsideAllowlist), "\(target.displayPath)")
            #expect(FileManager.default.fileExists(atPath: target.path))
        }
    }
}
