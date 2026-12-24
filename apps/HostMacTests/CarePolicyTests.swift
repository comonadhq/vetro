import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Care Policy Pure Verdict Tests")
struct CarePolicyTests {
    private static let home = "/tmp/vetro-test-home"
    private static let auditDir = "/tmp/vetro-test-home/Library/Application Support/uk.co.comonad.vetro.host/care-audit"

    @Test(
        "Care policy allows regular files in Caches/Logs and denies protected paths [control:care-policy-allowlist]",
        arguments: Self.cleanupPolicyCases
    )
    func cleanupVerdictEnforcesStrictAllowlist(candidate: CleanupCandidate, expected: CareVerdict) {
        #expect(careVerdict(.cleanup(candidate)) == expected)
    }

    @Test(
        "Uninstall policy refuses Vetro for Mac, running apps, /System, restricted, and symlink bundles",
        arguments: Self.uninstallPolicyCases
    )
    func uninstallVerdictEnforcesBundleSafety(candidate: UninstallCandidate, expected: CareVerdict) {
        #expect(careVerdict(.uninstall(candidate)) == expected)
    }

    @Test("CarePreviewLedger confirms or cancels only the newest preview of its Session")
    func previewLedgerConsumesOnlyNewestPreviewOfSession() {
        var ledger = CarePreviewLedger()
        let sessionA = UUID()
        let sessionB = UUID()
        let oldID = UUID()
        let newID = UUID()
        let oldPreview = CarePreview(previewID: oldID, sessionID: sessionA, kind: .cleanup([]))
        let newPreview = CarePreview(previewID: newID, sessionID: sessionA, kind: .cleanup([]))

        let now = ContinuousClock.now
        ledger.record(oldPreview, at: now)
        ledger.record(newPreview, at: now)

        #expect(ledger.confirmIfNewest(previewID: oldID, sessionID: sessionA, at: now) == nil)
        #expect(ledger.confirmIfNewest(previewID: newID, sessionID: sessionB, at: now) == nil)
        #expect(ledger.confirmIfNewest(previewID: newID, sessionID: sessionA, at: now) == newPreview)
        #expect(ledger.confirmIfNewest(previewID: newID, sessionID: sessionA, at: now) == nil)

        ledger.record(newPreview, at: now)
        #expect(ledger.cancelIfNewest(previewID: oldID, sessionID: sessionA) == nil)
        #expect(ledger.cancelIfNewest(previewID: newID, sessionID: sessionA) == newPreview)
        #expect(ledger.latestPreview == nil)
    }

    private static var cleanupPolicyCases: [(CleanupCandidate, CareVerdict)] {
        [
            (
                makeCleanup("\(home)/Library/Caches/com.example.tool/blob.cache"),
                .allow(.removeCleanupFile(category: .userCaches))
            ),
            (makeCleanup("\(home)/Library/Logs/ExampleApp/run.log"), .allow(.removeCleanupFile(category: .userLogs))),
            (makeCleanup("\(home)/Library/Caches"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Library/Logs"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Library/caches/com.example/a.bin"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Documents/report.pdf"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Desktop/notes.txt"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Pictures/photo.jpg"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Movies/clip.mov"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Library/Mobile Documents/com~apple~CloudDocs/doc.txt"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Library/Containers/com.example.app/Data/Library/Caches/a.bin"), .deny(.appContainer)),
            (makeCleanup("\(home)/Library/Group Containers/group.example/cache.bin"), .deny(.appContainer)),
            (makeCleanup("\(home)/Library/Caches/com.apple.Safari/cache.db"), .deny(.appleOwnedPath)),
            (makeCleanup("\(home)/Library/Logs/Com.Apple.CoreServices/a.log"), .deny(.appleOwnedPath)),
            (makeCleanup("\(auditDir)/care-audit.jsonl"), .deny(.auditLogProtected)),
            (
                makeCleanup(
                    "\(home)/Library/Caches/com.example/link.txt",
                    resolvedPath: "\(home)/Documents/secret.txt",
                    isSymlink: true
                ),
                .deny(.symlink)
            ),
            (
                makeCleanup(
                    "\(home)/Library/Caches/com.example/escape/file.txt",
                    resolvedPath: "\(home)/Documents/file.txt",
                    hasSymlinkAncestor: true
                ),
                .deny(.symlink)
            ),
            (makeCleanup("\(home)/Library/Caches/com.example/../Documents/secret.txt"), .deny(.outsideAllowlist)),
            (makeCleanup("\(home)/Library/Caches/com.example/folder", isRegularFile: false), .deny(.notRegularFile)),
            (makeCleanup("\(home)/Library/Caches/com.example/sip.bin", isRestricted: true), .deny(.systemProtected)),
            (
                makeCleanup("\(home)/Library/Caches/com.example/locked.bin", isReadableAndWritable: false),
                .deny(.permissionDenied)
            )
        ]
    }

    private static var uninstallPolicyCases: [(UninstallCandidate, CareVerdict)] {
        [
            (
                makeUninstall("/Applications/Sketch.app", bundleID: "com.bohemiancoding.sketch3"),
                .allow(.trashAppBundle)
            ),
            (makeUninstall("\(home)/Applications/Demo.app", bundleID: "org.demo.app"), .allow(.trashAppBundle)),
            (makeUninstall("/System/Applications/Safari.app", bundleID: "com.apple.Safari"), .deny(.systemProtected)),
            (
                makeUninstall(
                    "/Applications/Safari.app",
                    resolvedPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
                    bundleID: "com.apple.Safari"
                ),
                .deny(.systemProtected)
            ),
            (makeUninstall("/Applications/Locked.app", isRestricted: true), .deny(.restrictedBundle)),
            (
                makeUninstall("/Applications/Pages.app", bundleID: "com.apple.iWork.Pages"),
                .deny(.restrictedBundle)
            ),
            (makeUninstall("/Applications/NoBundleID.app", bundleID: nil), .deny(.notAppBundle)),
            (
                makeUninstall("/Applications/VetroHost.app", bundleID: "org.example.app"),
                .deny(.vetroHostProtected)
            ),
            (
                makeUninstall("/Applications/CustomVetro.app", bundleID: "uk.co.comonad.vetro.host"),
                .deny(.vetroHostProtected)
            ),
            (makeUninstall("/Applications/OpenApp.app", isRunning: true), .deny(.runningApp)),
            (makeUninstall("/Applications/Linked.app", isSymlink: true), .deny(.symlink)),
            (makeUninstall("/Applications/Outer.app/Contents/Helpers/Inner.app"), .deny(.outsideAllowlist)),
            (makeUninstall("\(home)/Documents/Fake.app"), .deny(.outsideAllowlist)),
            (makeUninstall("/applications/Sketch.app"), .deny(.outsideAllowlist)),
            (makeUninstall("/Applications/NotAnApp", isAppBundle: false), .deny(.notAppBundle)),
            (makeUninstall("/Applications/RootOwned.app", isWritable: false), .deny(.permissionDenied))
        ]
    }

    @Test("Combining mark after slash splits on slash bytes and never leaves slash inside a component")
    func combiningMarkAfterSlashNeverLeavesSlashInsidePathComponent() throws {
        let components = try #require(CarePathNormalizer.components(of: "/Applications/Foo/\u{0301}Bar.app"))
        #expect(components.count == 3)
        #expect(components.allSatisfy { !$0.utf8.contains(UInt8(ascii: "/")) })
        #expect(CarePathNormalizer.components(of: "/Applications/Foo/\u{0301}/../Bar.app") == nil)
    }

    private static func makeCleanup(
        _ path: String,
        resolvedPath: String? = nil,
        isRegularFile: Bool = true,
        isSymlink: Bool = false,
        hasSymlinkAncestor: Bool = false,
        isRestricted: Bool = false,
        isReadableAndWritable: Bool = true
    ) -> CleanupCandidate {
        CleanupCandidate(
            homeDirectoryPath: home,
            candidatePath: path,
            resolvedPath: resolvedPath ?? path,
            auditLogDirectoryPath: auditDir,
            isRegularFile: isRegularFile,
            isSymlink: isSymlink,
            hasSymlinkAncestor: hasSymlinkAncestor,
            isRestricted: isRestricted,
            isReadableAndWritable: isReadableAndWritable
        )
    }

    private static func makeUninstall(
        _ path: String,
        resolvedPath: String? = nil,
        bundleID: String? = "org.example.app",
        isDirectory: Bool = true,
        isAppBundle: Bool = true,
        isSymlink: Bool = false,
        hasSymlinkAncestor: Bool = false,
        isRestricted: Bool = false,
        isRunning: Bool = false,
        isWritable: Bool = true
    ) -> UninstallCandidate {
        UninstallCandidate(
            homeDirectoryPath: home,
            bundlePath: path,
            resolvedPath: resolvedPath ?? path,
            bundleID: bundleID,
            hostBundleID: "uk.co.comonad.vetro.host",
            hostBundlePath: "/Applications/VetroHost.app",
            isDirectory: isDirectory,
            isAppBundle: isAppBundle,
            isSymlink: isSymlink,
            hasSymlinkAncestor: hasSymlinkAncestor,
            isRestricted: isRestricted,
            isRunning: isRunning,
            isWritable: isWritable
        )
    }
}
