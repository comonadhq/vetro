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

    @Test("A file below the marker of a sync tool stays, at the scan and at the move [control:clean-synced-folder]")
    func markerKeepsTheFile() throws {
        let fixture = try CleanMacFixture()
        let films = Self.markers.indices.map { "Work \($0)/Shared/2026/film.mov" }
        for film in films {
            try fixture.write(film, bytes: 200_000)
        }
        let found = targets(of: .largeFiles, in: fixture)
        for (index, marker) in Self.markers.enumerated() {
            try fixture.write("Work \(index)/Shared/" + marker, bytes: 100)
        }

        let groups = scan(fixture.scanner())
        let skipped = try reasons(of: .largeFiles, in: groups)
        #expect(try findings(of: .largeFiles, in: groups).items.map(\.path) == ["~/Documents/holiday.mov"])
        for (film, marker) in zip(films, Self.markers) {
            #expect(skipped["~/" + film] == .inCloud, "\(marker)")
            let target = try #require(found.first { $0.displayPath == "~/" + film })
            let end = CleanupRemover(scanner: fixture.scanner()).remove(target, inStep: Self.runs)
            #expect(end == .kept(.inCloud), "\(marker)")
            #expect(fixture.exists(film), "\(marker)")
        }
    }

    @Test("The usual folder of a sync client stays out with no marker")
    func clientFolderStaysOut() throws {
        let fixture = try CleanMacFixture()
        let folders = ["Nextcloud", "Dropbox (Personal)", "OneDrive - Company", "My Drive", "Sync", "MEGA"]
        for folder in folders {
            try fixture.write(folder + "/film.mov", bytes: 200_000)
            try fixture.write("Movies/\(folder)/film.mov", bytes: 200_000)
        }
        let files = try findings(of: .largeFiles, in: scan(fixture.scanner())).items.map(\.path)
        #expect(Set(files) == Set(["~/Documents/holiday.mov"] + folders.map { "~/Movies/\($0)/film.mov" }))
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
