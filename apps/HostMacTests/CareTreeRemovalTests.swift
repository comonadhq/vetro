import CoreProtocol
import Darwin
import Foundation
import Testing
@testable import VetroHost

@Suite("Care Tree Removal")
struct CareTreeRemovalTests {
    private static let deepName = String(repeating: "d", count: 200)
    private static let deepLevels = 8
    private let tool = "Library/Caches/com.example.tool"

    @Test("A folder goes with its content, and the target of a link in it stays [control:clean-tree-link]")
    func linkTargetStays() throws {
        let fixture = try CleanMacFixture()
        try FileManager.default.createSymbolicLink(
            at: fixture.url(tool + "/deep/escape"),
            withDestinationURL: fixture.url("Documents")
        )
        let removal = try remove(tool, in: fixture)

        #expect(removal == CareTreeRemoval(removedBytes: 8192))
        #expect(!fixture.exists(tool))
        #expect(fixture.exists("Documents/notes.txt"))
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
    }

    @Test("A file with a second name outside frees no space")
    func secondNameFreesNothing() throws {
        let fixture = try CleanMacFixture()
        #expect(link(fixture.url(tool + "/deep/item.bin").path, fixture.url("Desktop/outside.bin").path) == 0)
        #expect(try remove(tool, in: fixture) == CareTreeRemoval(removedBytes: 0))
        #expect(fixture.exists("Desktop/outside.bin"))
    }

    @Test("A folder that a different one replaced stays complete [control:clean-tree-swap]")
    func replacedFolderStays() throws {
        let fixture = try CleanMacFixture()
        let target = fixture.url(tool).path
        let other = fixture.url("Documents").path
        let aside = fixture.url("aside").path
        let files = CareFiles(onBeforeRemoveStage: {
            _ = Darwin.rename(target, aside)
            _ = Darwin.rename(other, target)
        })
        let removal = try remove(tool, in: fixture, files: files)

        #expect(removal == CareTreeRemoval(refusal: .disappeared))
        #expect(fixture.exists(tool + "/notes.txt"))
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
    }

    @Test("A folder that moves out of the home folder stays")
    func movedParentStays() throws {
        let fixture = try CleanMacFixture()
        try fixture.write("Library/Logs/Vendor/item/run.log", bytes: 4096)
        let vendor = fixture.url("Library/Logs/Vendor").path
        let moved = fixture.url("Documents/Vendor").path
        let files = CareFiles(onBeforeRemoveStage: { _ = Darwin.rename(vendor, moved) })
        let removal = try remove("Library/Logs/Vendor/item", in: fixture, files: files)

        #expect(removal.refusal == .outsideAllowlist)
        #expect(fixture.exists("Documents/Vendor/item/run.log"))
    }

    @Test(
        "A lost right stops the removal and gives the rest back with its name [control:clean-tree-interrupt]",
        arguments: 3 ... 7
    )
    func interruptedRemovalGivesTheRestBack(refusedStep: Int) throws {
        let fixture = try CleanMacFixture()
        for index in 0 ..< 200 {
            try fixture.write(tool + "/many/file-\(index)", bytes: 4096)
        }
        var steps = 0
        let removal = try remove(tool, in: fixture) { step in
            steps += 1
            guard steps != refusedStep else {
                return false
            }
            step()
            return true
        }

        #expect(removal.refusal == .interrupted)
        #expect(removal.recoveryPaths.isEmpty)
        #expect(steps == refusedStep)
        #expect(fixture.exists(tool))
        let left = try FileManager.default.subpathsOfDirectory(atPath: fixture.url(tool).path).count
        #expect(left > 0 && left < 204)
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
    }

    @Test("Folders with no write right go, and a locked file stays with its folder [control:clean-tree-locked]")
    func lockedFileStays() throws {
        let fixture = try CleanMacFixture()
        let deep = fixture.url(tool + "/deep").path
        #expect(chmod(deep, 0o555) == 0)
        try fixture.write(tool + "/kept/locked.bin", bytes: 4096)
        #expect(chflags(fixture.url(tool + "/kept/locked.bin").path, UInt32(UF_IMMUTABLE)) == 0)
        let removal = try remove(tool, in: fixture)

        #expect(removal == CareTreeRemoval(removedBytes: 8192, refusal: .permissionDenied))
        #expect(!fixture.exists(tool + "/deep"))
        #expect(fixture.exists(tool + "/kept/locked.bin"))
    }

    @Test("A very deep folder goes completely")
    func deepFolderGoes() throws {
        let fixture = try CleanMacFixture()
        makeDeepFile(in: fixture)

        #expect(try remove(tool, in: fixture) == CareTreeRemoval(removedBytes: 12288))
        #expect(!fixture.exists(tool))
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
    }

    @Test("After a stop at any step, a very deep folder is back at its old place [control:clean-tree-deep-stop]")
    func stoppedRemovalGivesDeepFoldersBack() throws {
        var refusedStep = 3
        var isComplete = false
        while !isComplete, refusedStep < 100 {
            let fixture = try CleanMacFixture()
            makeDeepFile(in: fixture)
            var steps = 0
            let removal = try remove(tool, in: fixture) { step in
                steps += 1
                if steps != refusedStep {
                    step()
                }
                return steps != refusedStep
            }
            isComplete = removal.refusal == nil
            #expect(removal.recoveryPaths.isEmpty, "step \(refusedStep)")
            #expect(try stages(in: "Library/Caches", of: fixture).isEmpty, "step \(refusedStep)")
            #expect(fixture.exists(tool) == !isComplete, "step \(refusedStep)")
            #expect(hasDeepFile(in: fixture) == (removal.removedBytes % 8192 == 0), "step \(refusedStep)")
            if !isComplete {
                #expect(try remove(tool, in: fixture).refusal == nil, "step \(refusedStep)")
            }
            refusedStep += 1
        }
        #expect(refusedStep > 20)
    }

    @Test("A locked file in a very deep folder stays at its old place [control:clean-tree-deep-locked]")
    func lockedDeepFileStays() throws {
        let fixture = try CleanMacFixture()
        makeDeepFile(in: fixture, isLocked: true)
        let removal = try remove(tool, in: fixture)

        #expect(removal == CareTreeRemoval(removedBytes: 8192, refusal: .permissionDenied))
        #expect(hasDeepFile(in: fixture))
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
        unlockDeepFile(in: fixture)
        #expect(try remove(tool, in: fixture).refusal == nil)
    }

    @Test("When its old parent is gone, a deep folder gets a visible name and the report names only this folder")
    func deepFolderWithNoParentGetsAVisibleName() throws {
        let fixture = try CleanMacFixture()
        makeDeepFile(in: fixture)
        let removal = try remove(tool, in: fixture) { step in
            let stage = (try? stages(in: "Library/Caches", of: fixture).first).map { "Library/Caches/" + $0 }
            guard let stage, fixture.exists(stage + "/vetro-folder-1") else {
                step()
                return true
            }
            try? FileManager.default.removeItem(at: fixture.url(stage + "/com.example.tool"))
            return false
        }

        #expect(removal.refusal == .interrupted)
        #expect(removal.recoveryPaths.count == 1)
        let recovery = try #require(removal.recoveryPaths.first)
        #expect(recovery.hasPrefix(fixture.url("Library/Caches/vetro-recovered-").path))
        #expect(FileManager.default.fileExists(atPath: recovery))
        #expect(try stages(in: "Library/Caches", of: fixture).isEmpty)
        #expect(try remove(String(recovery.dropFirst(fixture.home.path.count + 1)), in: fixture).refusal == nil)
    }

    @Test("When a locked deep folder cannot go back, the report names no folder that is gone")
    func reportNamesOnlyFoldersThatExist() throws {
        let fixture = try CleanMacFixture()
        makeDeepFile(in: fixture, isLocked: true)
        let removal = try remove(tool, in: fixture) { step in
            let stage = (try? stages(in: "Library/Caches", of: fixture).first).map { "Library/Caches/" + $0 }
            if let stage, fixture.exists(stage + "/vetro-folder-2") {
                try? FileManager.default.removeItem(at: fixture.url(stage + "/vetro-folder-1/" + Self.deepName))
            }
            step()
            return true
        }

        #expect(removal.refusal == .permissionDenied)
        #expect(!fixture.exists(tool))
        #expect(removal.recoveryPaths.count == 1)
        for path in removal.recoveryPaths {
            #expect(FileManager.default.fileExists(atPath: path + "/last.bin"), "\(path)")
        }
    }

    @Test("When a new folder takes the old name, the rest gets a visible name and the report names it")
    func recoveryNameIsVisible() throws {
        let fixture = try CleanMacFixture()
        try fixture.write(tool + "/kept/locked.bin", bytes: 4096)
        #expect(chflags(fixture.url(tool + "/kept/locked.bin").path, UInt32(UF_IMMUTABLE)) == 0)
        let target = fixture.url(tool)
        let files = CareFiles(onBeforeStageRestore: {
            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        })
        let removal = try remove(tool, in: fixture, files: files)

        let recovery = try #require(removal.recoveryPaths.first)
        #expect(recovery.contains("/vetro-recovered-"))
        #expect(FileManager.default.fileExists(atPath: recovery + "/kept/locked.bin"))
    }

    @Test("A link in the path of the item is refused")
    func linkInThePathIsRefused() throws {
        let fixture = try CleanMacFixture()
        try FileManager.default.createSymbolicLink(
            at: fixture.url("Linked"),
            withDestinationURL: fixture.url("Library")
        )
        let identity = try attributes(of: tool, in: fixture).identity
        let removal = CareFiles().removeTree(
            at: fixture.url("Linked/Caches/com.example.tool").path,
            withinRoot: fixture.home.path,
            expectedIdentity: identity,
            inStep: { step in step()
                return true
            },
            freed: { _ in }
        )
        #expect(removal == CareTreeRemoval(refusal: .symlink))
        #expect(fixture.exists(tool + "/deep/item.bin"))
    }

    private func remove(
        _ path: String,
        in fixture: CleanMacFixture,
        files: CareFiles = CareFiles(),
        inStep: CareStepGate = { step in step()
            return true
        }
    ) throws -> CareTreeRemoval {
        try files.removeTree(
            at: fixture.url(path).path,
            withinRoot: fixture.home.path,
            expectedIdentity: attributes(of: path, in: fixture).identity,
            inStep: inStep,
            freed: { _ in }
        )
    }

    private func attributes(of path: String, in fixture: CleanMacFixture) throws -> CareFileAttributes {
        try CareFiles().attributes(at: fixture.url(path).path, withinRoot: fixture.home.path).get()
    }

    private func makeDeepFile(in fixture: CleanMacFixture, isLocked: Bool = false) {
        var folderFD = open(fixture.url(tool).path, O_RDONLY | O_DIRECTORY)
        for _ in 0 ..< Self.deepLevels {
            #expect(mkdirat(folderFD, Self.deepName, 0o700) == 0)
            let next = openat(folderFD, Self.deepName, O_RDONLY | O_DIRECTORY)
            close(folderFD)
            folderFD = next
        }
        let file = openat(folderFD, "last.bin", O_CREAT | O_WRONLY, 0o600)
        let content = [UInt8](repeating: 1, count: 4096)
        #expect(write(file, content, content.count) == content.count)
        if isLocked {
            #expect(fchflags(file, UInt32(UF_IMMUTABLE)) == 0)
        }
        close(file)
        close(folderFD)
    }

    private func hasDeepFile(in fixture: CleanMacFixture) -> Bool {
        let file = openDeepFile(in: fixture)
        defer { close(file) }
        return file >= 0
    }

    private func unlockDeepFile(in fixture: CleanMacFixture) {
        let file = openDeepFile(in: fixture)
        #expect(fchflags(file, 0) == 0)
        close(file)
    }

    private func openDeepFile(in fixture: CleanMacFixture) -> Int32 {
        var folderFD = open(fixture.url(tool).path, O_RDONLY | O_DIRECTORY)
        for _ in 0 ..< Self.deepLevels where folderFD >= 0 {
            let next = openat(folderFD, Self.deepName, O_RDONLY | O_DIRECTORY)
            close(folderFD)
            folderFD = next
        }
        defer { close(folderFD) }
        return openat(folderFD, "last.bin", O_RDONLY)
    }

    private func stages(in folder: String, of fixture: CleanMacFixture) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: fixture.url(folder).path)
            .filter { $0.hasPrefix(".vetro-care-stage-") }
    }
}
