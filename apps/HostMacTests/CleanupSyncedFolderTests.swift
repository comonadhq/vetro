import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup Synced Folders")
struct CleanupSyncedFolderTests: CleanupScanReading {
    private static let markers = [
        ".stfolder", ".sync_4f2a.db", "._sync_4f2a.db", ".dropbox", ".dropbox.cache", ".csync_journal.db",
        ".owncloudsync.log", ".nextcloudsync.log", ".tmp.driveupload", ".tmp.drivedownload", ".megaignore", ".debris",
        ".sync", ".SynologyWorkingDirectory"
    ]
    private let film = "Work/Shared/2026/film.mov"

    @Test(
        "A file below the marker of a sync tool stays, at the scan and at the move [control:clean-synced-folder]",
        arguments: markers
    )
    func markerKeepsTheFile(marker: String) throws {
        let fixture = try CleanMacFixture()
        try fixture.write(film, bytes: 200_000)
        let found = try target(film, of: .largeFiles, in: fixture)
        try fixture.write("Work/Shared/" + marker, bytes: 100)

        let groups = scan(fixture.scanner())
        #expect(try reasons(of: .largeFiles, in: groups)["~/" + film] == .inCloud)
        #expect(try findings(of: .largeFiles, in: groups).items.map(\.path) == ["~/Documents/holiday.mov"])
        #expect(CleanupRemover(scanner: fixture.scanner()).remove(found, inStep: Self.runs) == .kept(.inCloud))
        #expect(fixture.exists(film))
    }

    @Test("The usual folder of a sync client stays out with no marker", arguments: [
        "Nextcloud", "Dropbox (Personal)", "OneDrive - Company", "My Drive", "Sync", "MEGA"
    ])
    func clientFolderStaysOut(folder: String) throws {
        let fixture = try CleanMacFixture()
        try fixture.write(folder + "/film.mov", bytes: 200_000)
        try fixture.write("Movies/\(folder)/film.mov", bytes: 200_000)
        let files = try findings(of: .largeFiles, in: scan(fixture.scanner())).items.map(\.path)
        #expect(Set(files) == ["~/Documents/holiday.mov", "~/Movies/\(folder)/film.mov"])
    }

    @Test("Settings of a sync client in the home folder hide no file, and a synced home folder hides each one")
    func homeFolderHasSettings() throws {
        let fixture = try CleanMacFixture()
        try fixture.write(".dropbox/info.json", bytes: 100)
        #expect(try findings(of: .largeFiles, in: scan(fixture.scanner())).items.count == 1)
        try fixture.write(".stfolder/marker", bytes: 100)
        let groups = scan(fixture.scanner())
        for kind in [CleanupGroupKind.largeFiles, .oldInstallers, .appLeftovers] {
            #expect(try findings(of: kind, in: groups).items.isEmpty, "\(kind)")
        }
    }
}
