import CoreProtocol
import Darwin
import Foundation
import Synchronization
import Testing
@testable import VetroHost

@Suite("Cleanup Scanner")
struct CleanupScannerTests: CleanupScanReading {
    @Test("A scan finds each group and none of the protected files [control:clean-groups-scan]")
    func scanFindsEachGroup() throws {
        let fixture = try CleanMacFixture()
        let groups = scan(fixture.scanner())

        #expect(groups.map(\.group.kind) == CleanupGroupKind.allCases)
        for (group, targets) in groups {
            let paths = Set(targets.map { String($0.path.dropFirst(fixture.home.path.count + 1)) })
            #expect(paths == CleanMacFixture.offered[group.kind], "\(group.kind)")
        }
    }

    @Test("Each item has its size on the disk, and a project and a simulator have a readable name")
    func itemsHaveSizesAndNames() throws {
        let fixture = try CleanMacFixture()
        let groups = scan(fixture.scanner())

        let build = try findings(of: .buildData, in: groups)
        #expect(Set(build.items.map(\.label)) == ["My-App", nil])
        #expect(build.items.allSatisfy { $0.sizeBytes == 8192 && !$0.isSizePartial })
        #expect(try findings(of: .simulators, in: groups).items.map(\.label) == ["Phone, iOS 27.3"])
        #expect(try findings(of: .largeFiles, in: groups).items.first?.path == "~/Documents/holiday.mov")
    }

    @Test("A group says what it skipped and why")
    func skippedItemsHaveReasons() throws {
        let fixture = try CleanMacFixture()
        let groups = scan(fixture.scanner())

        #expect(try reasons(of: .cachesAndLogs, in: groups) == [
            "~/Library/Caches/com.apple.Safari": .appleOwnedPath,
            "~/Library/Caches/org.sample.open": .runningApp,
            "~/Library/Caches/uk.co.comonad.vetro.host": .vetroHostProtected,
            "~/Library/Caches/GeoServices": .appleOwnedPath,
            "~/Library/Logs/DiagnosticReports": .appleOwnedPath
        ])
        #expect(try reasons(of: .simulators, in: groups).values.map(\.self) == [.inUse])
    }

    @Test("No group that is on at the start can reach a private folder [control:clean-private-safe]", arguments: [
        "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Library/Mail", "Library/Messages",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Containers", "Library/Group Containers",
        "Library/Application Support", "Library/Developer/Xcode/Archives", "Library/Developer/Xcode/UserData", ".ssh"
    ])
    func groupsThatAreOnStayAwayFromPrivateFolders(folder: String) {
        let parts = folder.split(separator: "/").map(String.init)
        for kind in CleanupGroupKind.allCases where kind.appsMakeItAgain {
            for path in [parts, parts + ["file"], parts + ["folder", "file"]] {
                #expect(CleanupPolicy.placeRefusal(for: path, kind: kind) == .outsideAllowlist)
            }
            #expect(!CleanupPlaces.places(for: kind).contains { parts.starts(with: $0.folder) })
        }
    }

    @Test("With no Full Disk Access, five groups work and the scan opens no protected folder [control:clean-no-access]")
    func limitedAccessOpensNoProtectedFolder() throws {
        let fixture = try CleanMacFixture()
        fixture.system.change { $0.access = .ownFolders }
        let files = PathRecordingFiles(CareFiles())
        let groups = scan(fixture.scanner(files: files))

        let blocked = groups.filter { $0.group.content == .needsFullDiskAccess }.map(\.group.kind)
        #expect(blocked == [.trash, .oldInstallers, .appLeftovers, .largeFiles])
        #expect(groups.filter { !$0.targets.isEmpty }.map(\.group.kind)
            == [.cachesAndLogs, .buildData, .packageCaches, .deviceSupport, .simulators])
        let protected = ["/.Trash", "/Downloads", "/Documents", "/Desktop", "/Library/Application Support"]
        #expect(!files.paths.contains { path in protected.contains { path.hasPrefix(fixture.home.path + $0) } })
        #expect(!files.didSearchLargeFiles)
    }

    @Test("A new file with an old path has a different fingerprint [control:clean-fingerprint]")
    func newFileHasANewFingerprint() throws {
        let fixture = try CleanMacFixture()
        let path = "Documents/holiday.mov"
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try fixture.setChange(of: path, to: date)
        let first = try largeFileFingerprint(in: fixture)
        #expect(try largeFileFingerprint(in: fixture) == first)

        try FileManager.default.moveItem(at: fixture.url(path), to: fixture.url("Desktop/old"))
        try fixture.write(path, bytes: 200_000)
        try fixture.setChange(of: path, to: date)
        let second = try largeFileFingerprint(in: fixture)
        try fixture.setChange(of: path, to: CleanMacFixture.later())
        let third = try largeFileFingerprint(in: fixture)
        #expect(Set([first, second, third]).count == 3)
    }

    private func largeFileFingerprint(in fixture: CleanMacFixture) throws -> UInt64 {
        let files = try findings(of: .largeFiles, in: scan(fixture.scanner())).items
        return try #require(files.first { $0.path == "~/Documents/holiday.mov" }).fingerprint
    }

    @Test("A folder that changed in the last 10 minutes stays [control:clean-in-use]")
    func recentlyChangedFolderIsInUse() throws {
        let fixture = try CleanMacFixture()
        let deepFile = CleanMacFixture.project + "/deep/item.bin"
        try fixture.setChange(of: deepFile, to: CleanMacFixture.later().addingTimeInterval(-300))
        let groups = scan(fixture.scanner())

        let project = "~/" + CleanMacFixture.project
        #expect(try reasons(of: .buildData, in: groups) == [project: .inUse])
        #expect(try !findings(of: .buildData, in: groups).items.contains { $0.path == project })
    }

    @Test("A leftover that a tool still writes to does not show, at any depth")
    func livingLeftoverDoesNotShow() throws {
        let fixture = try CleanMacFixture()
        let folder = "Library/Application Support/org.gone.app"
        try fixture.setChange(of: folder + "/deep/item.bin", to: CleanMacFixture.later().addingTimeInterval(-86400))
        let leftovers = try findings(of: .appLeftovers, in: scan(fixture.scanner()))
        #expect(leftovers.items.map(\.path) == ["~/Library/Preferences/org.gone.app.plist"])
    }

    @Test("Each file is in one group only, also a large installer [control:clean-one-group]")
    func fileIsInOneGroup() throws {
        let fixture = try CleanMacFixture()
        for path in ["Downloads/Old Suite.xip", "Downloads/New Suite.xip", "go/pkg/mod/cache/tool.zip"] {
            try fixture.write(path, bytes: 200_000)
        }
        let yesterday = CleanMacFixture.later().addingTimeInterval(-86400)
        try fixture.setChange(of: "Downloads/New Suite.xip", to: yesterday)
        let groups = scan(fixture.scanner())

        #expect(try Set(findings(of: .oldInstallers, in: groups).items.map(\.path))
            == ["~/Downloads/Old Suite.xip", "~/Downloads/Old Tool.dmg"])
        #expect(try Set(findings(of: .largeFiles, in: groups).items.map(\.path))
            == ["~/Downloads/New Suite.xip", "~/Documents/holiday.mov"])
        #expect(try findings(of: .packageCaches, in: groups).items.contains { $0.path == "~/go/pkg/mod" })
    }

    @Test("A large file in a document package stays out")
    func packageContentStaysOut() throws {
        let fixture = try CleanMacFixture()
        try fixture.write("Documents/Film.project/media/large.mov", bytes: 200_000)
        let package = fixture.url("Documents/Film.project").path
        fixture.system.change { $0.packages = [package] }
        let files = try findings(of: .largeFiles, in: scan(fixture.scanner()))
        #expect(files.items.map(\.path) == ["~/Documents/holiday.mov"])
    }

    @Test("A copy that shares its blocks with a file outside frees no space")
    func sharedBlocksDoNotCount() throws {
        let fixture = try CleanMacFixture()
        let original = fixture.url("Library/Caches/com.example.tool/deep/item.bin").path
        #expect(clonefile(original, fixture.url("Desktop/copy.bin").path, 0) == 0)
        let size = CareFiles().size(
            at: fixture.url("Library/Caches/com.example.tool").path,
            deadline: ContinuousClock.now + .seconds(5),
            now: { ContinuousClock.now }
        )
        #expect(size.bytes == 8192)
        #expect(size.allocatedBytes == 0)
    }

    @Test("The rest of a removal that a crash ended is an item of the next scan")
    func restOfACrashIsAnItem() throws {
        let fixture = try CleanMacFixture()
        let rest = CareFiles.stageNamePrefix + UUID().uuidString
        try fixture.write("go/pkg/" + rest + "/mod/rest.bin", bytes: 4096)
        try fixture.write("go/pkg/other/file.bin", bytes: 4096)
        try fixture.write("Library/Caches/" + rest + "/tool/rest.bin", bytes: 4096)
        let groups = scan(fixture.scanner())

        let packages = try findings(of: .packageCaches, in: groups).items.map(\.path)
        #expect(Set(packages) == ["~/Library/Caches/Homebrew", "~/.npm/_cacache", "~/go/pkg/" + rest])
        #expect(try findings(of: .cachesAndLogs, in: groups).items.contains { $0.path == "~/Library/Caches/" + rest })
    }

    @Test("A folder that the scan did not read to the end stays")
    func unreadFolderStays() throws {
        let fixture = try CleanMacFixture()
        for index in 0 ..< 60 {
            try fixture.write("Library/Caches/com.example.tool/many-\(index)/file", bytes: 4096)
        }
        let calls = Mutex(0)
        let start = ContinuousClock.now
        let scanner = fixture.scanner(now: {
            start + .seconds(calls.withLock { count in
                count += 1
                return count > 40 ? 30 : 0
            })
        })
        let found = try findings(of: .cachesAndLogs, in: scan(scanner))
        #expect(found.didStopEarly)
        #expect(!found.items.contains { $0.path == "~/Library/Caches/com.example.tool" })
    }

    @Test("A new installer and a leftover of an app maker that is present do not show")
    func youngInstallersAndPresentMakersDoNotShow() throws {
        let fixture = try CleanMacFixture()
        try fixture.setChange(of: "Downloads/Old Tool.dmg", to: CleanMacFixture.later().addingTimeInterval(-86400))
        fixture.system.change { $0.installedApps.insert("org.gone.other") }
        let groups = scan(fixture.scanner())

        #expect(try findings(of: .oldInstallers, in: groups).items.isEmpty)
        #expect(try findings(of: .appLeftovers, in: groups).items.isEmpty)
    }

    @Test("A file that is only in the cloud and a folder of a sync service stay out")
    func cloudFilesStayOut() throws {
        let fixture = try CleanMacFixture()
        let documents = fixture.url("Documents").path
        fixture.system.change { $0.cloudPaths = [documents] }
        let groups = scan(fixture.scanner())
        #expect(try findings(of: .largeFiles, in: groups).items.isEmpty)
    }

    @Test("A stop keeps the groups that are complete and starts no other group [control:clean-stop-scan]")
    func stopKeepsFinishedGroups() throws {
        let fixture = try CleanMacFixture()
        let didStop = Mutex(false)
        var kinds: [CleanupGroupKind] = []
        fixture.scanner().scan(shouldStop: { didStop.withLock { $0 } }, report: { step in
            if case let .group(group, _) = step {
                kinds.append(group.kind)
                didStop.withLock { $0 = group.kind == .buildData }
            }
        })
        #expect(kinds == [.cachesAndLogs, .buildData])
    }

    @Test("A scan with no time left says that it stopped early and gives a partial list")
    func timeLimitIsHonest() throws {
        let fixture = try CleanMacFixture()
        let limits = CleanupScanLimits(eachGroup: .zero)
        let groups = scan(fixture.scanner(limits: limits))
        #expect(try findings(of: .cachesAndLogs, in: groups).didStopEarly)
        #expect(try findings(of: .cachesAndLogs, in: groups).items.isEmpty)
    }

    @Test("A long group sends the largest items and counts the rest [control:clean-list-limit]")
    func longGroupCountsTheRest() throws {
        let fixture = try CleanMacFixture()
        for index in 0 ..< 520 {
            try fixture.write(".Trash/file-\(index)", bytes: index < 505 ? 8192 : 4096)
        }
        let trash = try findings(of: .trash, in: scan(fixture.scanner()))

        #expect(trash.items.count == 500)
        #expect(trash.items.allSatisfy { $0.sizeBytes == 8192 })
        #expect(trash.unlistedCount == 21)
        #expect(trash.unlistedBytes == 6 * 8192 + 15 * 4096)
        let event = CleanupScanEvent.group(CleanupGroup(kind: .trash, content: .found(trash)))
        #expect(try ControlMessage.cleanup(.scanEvent(requestID: UUID(), event)).encode().count <= 61440)
    }

    @Test("Two names of one file count one time, and only when the last name goes")
    func hardLinksCountOneTime() throws {
        let fixture = try CleanMacFixture()
        let inside = fixture.url("Library/Caches/com.example.tool/deep/item.bin").path
        #expect(link(inside, fixture.url("Library/Caches/com.example.tool/deep/twin.bin").path) == 0)
        let size = CareFiles().size(
            at: fixture.url("Library/Caches/com.example.tool").path,
            deadline: ContinuousClock.now + .seconds(5),
            now: { ContinuousClock.now }
        )
        #expect(size.allocatedBytes == 8192)
        #expect(link(inside, fixture.url("Desktop/outside.bin").path) == 0)
        let shared = CareFiles().size(
            at: fixture.url("Library/Caches/com.example.tool").path,
            deadline: ContinuousClock.now + .seconds(5),
            now: { ContinuousClock.now }
        )
        #expect(shared.allocatedBytes == 0)
    }
}

private final class PathRecordingFiles: CareFilePort {
    private let files: CareFiles
    private let record = Mutex<(paths: [String], didSearchLargeFiles: Bool)>(([], false))

    init(_ files: CareFiles) {
        self.files = files
    }

    var paths: [String] {
        record.withLock { $0.paths }
    }

    var didSearchLargeFiles: Bool {
        record.withLock { $0.didSearchLargeFiles }
    }

    func forEachDirectoryEntry(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        record.withLock { $0.paths.append(path) }
        return files.forEachDirectoryEntry(at: path, deadline: deadline, now: now, visit: visit)
    }

    func attributes(at path: String, withinRoot rootPath: String?) -> Result<CareFileAttributes, CareDenialReason> {
        record.withLock { $0.paths.append(path) }
        return files.attributes(at: path, withinRoot: rootPath)
    }

    func size(
        at path: String,
        deadline: ContinuousClock.Instant,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareDirectorySizeResult {
        files.size(at: path, deadline: deadline, now: now)
    }

    func readAppBundleMetadata(
        at bundlePath: String,
        deadline: ContinuousClock.Instant?,
        now: @Sendable () -> ContinuousClock.Instant
    ) -> CareAppBundleMetadata {
        files.readAppBundleMetadata(at: bundlePath, deadline: deadline, now: now)
    }

    func forEachLargeFile(
        below rootPath: String,
        atLeast minimumBytes: UInt64,
        within limit: CareWalkLimit,
        enter: ([String]) -> Bool,
        visit: (String) -> Void
    ) -> Result<Bool, CareDenialReason> {
        record.withLock { $0.didSearchLargeFiles = true }
        return files.forEachLargeFile(
            below: rootPath,
            atLeast: minimumBytes,
            within: limit,
            enter: enter,
            visit: visit
        )
    }

    func removeTree(
        at _: String,
        withinRoot _: String,
        expectedIdentity _: CareFileIdentity,
        inStep _: CareStepGate,
        freed _: (UInt64) -> Void
    ) -> CareTreeRemoval {
        CareTreeRemoval(refusal: .permissionDenied)
    }

    func trash(
        at _: String,
        expectedIdentity _: CareFileIdentity?,
        withinRoot _: String?,
        expectedRootIdentity _: CareFileIdentity?,
        item _: CareTrashItem
    ) -> Result<URL, CareFileMutationError> {
        .failure(CareFileMutationError(.permissionDenied))
    }
}
