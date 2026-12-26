import CoreProtocol
import Darwin
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup Trash")
@MainActor
struct CleanupTrashTests: CleanupScanReading {
    private let film = "Documents/holiday.mov"

    @Test("macOS knows the old place of a moved item, and the log has both names [control:clean-put-back]")
    func movedItemsCanGoBack() async throws {
        let mac = try await CleanMacSession.start()
        try mac.fixture.write("Library/HTTPStorages/org.gone.app/data", bytes: 4096)
        let paths = ["Library/Application Support/org.gone.app", "Library/HTTPStorages/org.gone.app"]
        let result = try await mac.clean(mac.scan(), [.appLeftovers: paths.map { "~/" + $0 }])

        #expect(result.groups.map(\.removedCount) == [2])
        let oldPaths = mac.fixture.trash.oldPaths
        #expect(Set(oldPaths.values) == Set(paths.map { mac.fixture.url($0).path }))
        let moves = try #require(mac.records(of: "cleanup_confirm").last?.moves)
        #expect(moves.map(\.path) == paths.map { "~/" + $0 })
        for move in moves {
            #expect(oldPaths[move.trashName] == mac.fixture.home.path + move.path.dropFirst())
            #expect(mac.fixture.exists(".Trash/" + move.trashName))
        }
        await mac.end()
    }

    @Test("A different item that takes the place during the move goes back [control:clean-trash-wrong-item]")
    func wrongItemGoesBack() throws {
        let fixture = try CleanMacFixture()
        let aside = fixture.url("Desktop/film.mov")
        let other = fixture.url("Documents/notes.txt")
        let end = try remove(film, in: fixture) { item in
            try FileManager.default.moveItem(at: item, to: aside)
            try FileManager.default.moveItem(at: other, to: item)
            return try fixture.trash.move(item)
        }

        #expect(end == .kept(.disappeared))
        #expect(try Data(contentsOf: fixture.url(film)).count == 4096)
        #expect(fixture.exists("Desktop/film.mov"))
        #expect(!fixture.exists(".Trash/holiday.mov"))
    }

    @Test("When the old place of a wrong item is taken, it gets a visible name and the result names it")
    func wrongItemGetsAVisibleName() throws {
        let fixture = try CleanMacFixture()
        let aside = fixture.url("Desktop/film.mov")
        let other = fixture.url("Documents/notes.txt")
        let end = try remove(film, in: fixture) { item in
            try FileManager.default.moveItem(at: item, to: aside)
            try FileManager.default.moveItem(at: other, to: item)
            let moved = try fixture.trash.move(item)
            try Data("new".utf8).write(to: item)
            return moved
        }

        guard case let .kept(.disappeared, 0, recoveryPaths) = end, let recoveryPath = recoveryPaths.first else {
            Issue.record("Expected a recovery path, got \(end)")
            return
        }
        #expect(recoveryPath.hasPrefix(fixture.url("Documents/vetro-recovered-").path))
        #expect(try Data(contentsOf: URL(fileURLWithPath: recoveryPath)).count == 4096)
        #expect(try Data(contentsOf: fixture.url(film)) == Data("new".utf8))
    }

    @Test("An item that changed its place or its content before the move stays")
    func changedItemStays() throws {
        for change in ["swap", "link", "folder"] {
            let fixture = try CleanMacFixture()
            let documents = fixture.url("Documents")
            let place = fixture.url(film)
            let files = CareFiles(
                homeDirectoryPath: fixture.home.path,
                moveToTrash: { [trash = fixture.trash] in try trash.move($0) },
                onBeforeTrashRename: {
                    let aside = fixture.url("Desktop/aside")
                    _ = Darwin.rename(change == "folder" ? documents.path : place.path, aside.path)
                    switch change {
                    case "swap": try? Data("other".utf8).write(to: place)
                    case "link": _ = symlink(aside.path, place.path)
                    default: _ = symlink(aside.path, documents.path)
                    }
                }
            )
            let item = try target(film, of: .largeFiles, in: fixture)
            let end = CleanupRemover(scanner: fixture.scanner(files: files)).remove(item, inStep: Self.runs)
            let reasons: [String: CareDenialReason] = [
                "swap": .disappeared, "link": .symlink, "folder": .outsideAllowlist
            ]
            #expect(try end == .kept(#require(reasons[change])), "\(change)")
            #expect(fixture.trash.oldPaths.isEmpty)
        }
    }

    @Test("When macOS refuses the move, the item stays and the result says why")
    func refusedMoveKeepsTheItem() throws {
        let fixture = try CleanMacFixture()
        let end = try remove(film, in: fixture) { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(end == .kept(.permissionDenied))
        #expect(fixture.exists(film))
    }

    private func remove(
        _ path: String,
        in fixture: CleanMacFixture,
        moveToTrash: @escaping @Sendable (URL) throws -> URL
    ) throws -> CleanupItemEnd {
        let files = CareFiles(homeDirectoryPath: fixture.home.path, moveToTrash: moveToTrash)
        let target = try target(path, of: .largeFiles, in: fixture)
        return CleanupRemover(scanner: fixture.scanner(files: files)).remove(target, inStep: Self.runs)
    }
}
