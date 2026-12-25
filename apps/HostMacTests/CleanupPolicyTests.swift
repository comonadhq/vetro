import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Cleanup Policy")
struct CleanupPolicyTests {
    private static let home = "/tmp/sample-home"

    @Test("Each group accepts its own places [control:care-policy-allowlist]", arguments: [
        ("Library/Caches/com.example.tool", .cachesAndLogs),
        ("Library/Logs/ExampleApp", .cachesAndLogs),
        ("Library/Caches/uk.co.maker.tool", .cachesAndLogs),
        ("Library/Caches/Google/Chrome", .otherCaches),
        ("Library/Caches/cloud-drive", .otherCaches),
        ("Library/Caches/Homebrew", .packageCaches),
        (".npm/_cacache", .packageCaches),
        ("Library/Developer/Xcode/DerivedData/App-x", .buildData),
        ("Library/Developer/Xcode/iOS DeviceSupport/26.1", .deviceSupport),
        (".Trash/Old", .trash),
        ("Downloads/Tool.dmg", .oldInstallers),
        ("Library/Application Support/org.gone.app", .appLeftovers),
        ("Documents/holiday.mov", .largeFiles)
    ] as [(String, CleanupGroupKind)])
    func placesOfEachGroup(path: String, kind: CleanupGroupKind) {
        let action: CareAllowedAction = kind.ending == .deleted ? .deleteCleanupItem : .trashCleanupItem
        #expect(CleanupPolicy.verdict(candidate(path, kind: kind)) == .allow(action))
    }

    @Test("Each group refuses other places", arguments: [
        ("Library/Caches", .cachesAndLogs),
        ("Library/caches/com.example.tool", .cachesAndLogs),
        ("Library/Caches/com.example.tool/deep", .cachesAndLogs),
        ("Library/Caches/Homebrew", .cachesAndLogs),
        ("Library/Caches/Google", .cachesAndLogs),
        ("Library/Caches/Google/AndroidStudio2027.1", .cachesAndLogs),
        ("Library/Caches/JetBrains", .cachesAndLogs),
        ("Library/Caches/pypoetry", .cachesAndLogs),
        ("Library/Caches/Homebrew", .otherCaches),
        ("Library/Caches/Google", .otherCaches),
        ("Library/Caches/com.example.tool/deep", .otherCaches),
        ("Library/Logs/ExampleApp", .otherCaches),
        (".npm", .packageCaches),
        (".yarn/berry/cache", .packageCaches),
        (".m2/repository", .packageCaches),
        ("Library/pnpm/store", .packageCaches),
        ("Library/Developer/Xcode/Archives/App", .buildData),
        ("Library/Developer/CoreDevice/x", .deviceSupport),
        ("Library/Developer/CoreSimulator/Devices/device_set.plist", .simulators),
        ("Downloads/Report.pdf", .oldInstallers),
        ("Documents/Tool.dmg", .oldInstallers),
        ("Library/Application Support/Notes", .appLeftovers),
        ("Library/Application Support/com.apple.notes", .appLeftovers),
        ("Library/Application Support/org.R-project.R", .appLeftovers),
        ("Library/Containers/org.gone.app", .appLeftovers),
        ("Library/Mail/box.mbox", .largeFiles),
        ("Pictures/Photos.photoslibrary/a.heic", .largeFiles),
        ("Documents/.git/pack.bin", .largeFiles),
        ("go/pkg/mod/cache/tool.zip", .largeFiles),
        ("Documents/App.xcarchive/dSYMs/App", .largeFiles),
        ("Machines/system.vmdk", .largeFiles)
    ] as [(String, CleanupGroupKind)])
    func otherPlaces(path: String, kind: CleanupGroupKind) {
        #expect(CleanupPolicy.verdict(candidate(path, kind: kind)) == .deny(.outsideAllowlist))
    }

    @Test("Only a folder with the ID of an app goes with no tap [control:clean-known-cache]", arguments: [
        ("com.example.tool", true), ("COM.Example.Tool", true), ("io.maker.tool", true), ("eu.maker.tool", true),
        ("com.1maker.tool", true), (CareFiles.stageNamePrefix + "x", true),
        ("cloud-drive", false), ("Firefox", false), ("com.example", false), ("notes.db.backup", false),
        ("electron-v1.2.3", false), ("v1.2.3", false), ("12.1.0", false), ("de.1.22", false), ("com..tool", false)
    ])
    func onlyAKnownCacheGoesWithNoTap(name: String, isKnown: Bool) {
        let path = "Library/Caches/" + name
        let known = CleanupPolicy.verdict(candidate(path, kind: .cachesAndLogs))
        let other = CleanupPolicy.verdict(candidate(path, kind: .otherCaches))
        #expect(known == (isKnown ? .allow(.deleteCleanupItem) : .deny(.outsideAllowlist)))
        #expect(other == (isKnown ? .deny(.outsideAllowlist) : .allow(.trashCleanupItem)))
    }

    @Test("A file in Caches is never a known cache")
    func fileInCachesNeedsATap() {
        let path = "Library/Caches/com.example.tool"
        #expect(CleanupPolicy.verdict(candidate(path, kind: .cachesAndLogs, isFile: true)) == .deny(.outsideAllowlist))
        #expect(CleanupPolicy.verdict(candidate(path, kind: .otherCaches, isFile: true)) == .allow(.trashCleanupItem))
    }

    @Test("A cache that holds work, data or programs of a tool stays in each group", arguments: [
        "Cypress", "JetBrains", "ms-playwright", "pypoetry", "rclone", "deno", "antidote", "antibody",
        "Google/AndroidStudio2027.1", "org.R-project.R"
    ])
    func cacheWithWorkStays(name: String) {
        for kind in [CleanupGroupKind.cachesAndLogs, .otherCaches] {
            #expect(CleanupPolicy.verdict(candidate("Library/Caches/" + name, kind: kind)) == .deny(.outsideAllowlist))
        }
    }

    @Test("Folders of Apple and of Vetro stay")
    func ownedFoldersStay() {
        #expect(verdict("Library/Caches/com.apple.Safari") == .deny(.appleOwnedPath))
        #expect(verdict("Library/Logs/DiagnosticReports") == .deny(.appleOwnedPath))
        #expect(CleanupPolicy.verdict(candidate("Library/Caches/CloudKit", kind: .otherCaches))
            == .deny(.appleOwnedPath))
        #expect(verdict("Library/Caches/uk.co.comonad.vetro.host") == .deny(.vetroHostProtected))
    }

    @Test("A state that is not safe wins over a permitted place")
    func unsafeStates() {
        let path = "Library/Caches/com.example.tool"
        #expect(verdict(path, isSymlink: true) == .deny(.symlink))
        #expect(verdict(path, resolved: "Documents") == .deny(.symlink))
        #expect(verdict(path, isRestricted: true) == .deny(.systemProtected))
        #expect(verdict(path, isParentWritable: false) == .deny(.permissionDenied))
        #expect(verdict(path, isOnHomeDisk: false) == .deny(.outsideAllowlist))
        #expect(verdict("Library/Logs/audit", audit: "Library/Logs/audit/care") == .deny(.auditLogProtected))
        #expect(verdict("../other/Library/Caches/x") == .deny(.outsideAllowlist))
    }

    @Test("An open app owns its folder and the folders of its helpers", arguments: [
        ("com.example.tool", true),
        ("com.example.tool.helper", true),
        ("com.example.toolbox", false),
        ("COM.EXAMPLE.TOOL", true),
        ("Firefox", true),
        ("MozillaCrashes", true),
        ("Browser", false),
        ("Ox", true),
        ("Night Owl", true),
        ("Oxen", false)
    ])
    func openAppOwnsItsFolders(name: String, isOpen: Bool) {
        #expect(CleanupPolicy.isAppOpen(
            path: "/home/Library/Caches/\(name)",
            kind: .cachesAndLogs,
            openApps: [
                CleanupOpenApp(identifier: "com.example.tool"),
                CleanupOpenApp(identifier: "org.mozilla.firefox"),
                CleanupOpenApp(identifier: "org.maker.main", names: ["Ox"]),
                CleanupOpenApp(names: ["Owl", "Night Owl.app"])
            ]
        ) == isOpen)
    }

    private func verdict(
        _ path: String,
        resolved: String? = nil,
        audit: String = "Library/Application Support/audit",
        isSymlink: Bool = false,
        isOnHomeDisk: Bool = true,
        isRestricted: Bool = false,
        isParentWritable: Bool = true
    ) -> CareVerdict {
        CleanupPolicy.verdict(CleanupCandidate(
            kind: .cachesAndLogs,
            homeDirectoryPath: Self.home,
            candidatePath: "\(Self.home)/\(path)",
            resolvedPath: "\(Self.home)/\(resolved ?? path)",
            auditLogDirectoryPath: "\(Self.home)/\(audit)",
            isRegularFile: false,
            isDirectory: !isSymlink,
            isSymlink: isSymlink,
            hasSymlinkAncestor: false,
            isOnHomeDisk: isOnHomeDisk,
            isRestricted: isRestricted,
            isParentWritable: isParentWritable
        ))
    }

    private func candidate(_ path: String, kind: CleanupGroupKind, isFile: Bool? = nil) -> CleanupCandidate {
        let isFile = isFile ?? [.oldInstallers, .largeFiles].contains(kind)
        return CleanupCandidate(
            kind: kind,
            homeDirectoryPath: Self.home,
            candidatePath: "\(Self.home)/\(path)",
            resolvedPath: "\(Self.home)/\(path)",
            auditLogDirectoryPath: "\(Self.home)/Library/Application Support/audit",
            isRegularFile: isFile,
            isDirectory: !isFile,
            isSymlink: false,
            hasSymlinkAncestor: false,
            isOnHomeDisk: true,
            isRestricted: false,
            isParentWritable: true
        )
    }
}
