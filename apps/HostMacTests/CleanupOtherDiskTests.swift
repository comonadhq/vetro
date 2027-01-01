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
        "An item on a different disk stays, in each group, at the scan and at the removal [control:clean-other-disk]"
    )
    func otherDiskStaysOut() throws {
        let fixture = try CleanMacFixture()
        let found = scan(fixture.scanner()).flatMap(\.targets)
        #expect(Set(found.map(\.kind)) == Set(CleanupGroupKind.allCases))
        let scanner = fixture.scanner(files: MountedFiles(files: fixture.files, mountPaths: found.map(\.path)))

        let groups = scan(scanner)
        for kind in CleanupGroupKind.allCases {
            #expect(try findings(of: kind, in: groups).items.isEmpty, "\(kind)")
        }
        for target in found {
            let end = CleanupRemover(scanner: scanner).remove(target, inStep: Self.runs)
            #expect(end == .kept(.outsideAllowlist), "\(target.displayPath)")
            #expect(FileManager.default.fileExists(atPath: target.path))
        }
    }
}
