import Darwin
import Foundation
import Synchronization
import Testing
@testable import VetroHost

@Suite("Care Directory Size")
struct CareDirectorySizeTests {
    @Test("A folder that becomes a link during the walk adds no bytes of its target [control:care-size-descriptor]")
    func swappedFolderDoesNotAddItsTarget() throws {
        let base = URL(
            fileURLWithPath: CareFiles.canonicalRealPath(FileManager.default.temporaryDirectory.path),
            isDirectory: true
        ).appendingPathComponent("vetro-size-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let bundle = base.appendingPathComponent("Tool.app", isDirectory: true)
        let resources = bundle.appendingPathComponent("Resources", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        for folder in [resources, outside] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data(count: 10).write(to: resources.appendingPathComponent("leaf.bin"))
        try Data(count: 1_000_000).write(to: outside.appendingPathComponent("leaf.bin"))
        try FileManager.default.createSymbolicLink(
            at: bundle.appendingPathComponent("Linked"),
            withDestinationURL: outside
        )

        let didSwap = Mutex(false)
        let files = CareFiles(readDirectoryEntry: { directory in
            let entry = readdir(directory)
            let isInsideResources = CareFiles.pathForOpenDescriptor(dirfd(directory)) == resources.path
            let shouldSwap = didSwap.withLock { done in
                defer { done = done || isInsideResources }
                return isInsideResources && !done
            }
            if shouldSwap {
                _ = Darwin.rename(resources.path, base.appendingPathComponent("Moved").path)
                _ = Darwin.symlink(outside.path, resources.path)
            }
            return entry
        })

        let result = files.size(
            at: bundle.path,
            deadline: ContinuousClock.now + .seconds(5),
            now: { ContinuousClock.now }
        )

        #expect(didSwap.withLock { $0 })
        #expect(result == CareDirectorySizeResult(bytes: 10, didHitTimeLimit: false))
    }
}
