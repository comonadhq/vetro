import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("Care Policy Pure Verdict Tests")
struct CarePolicyTests {
    private static let home = "/tmp/vetro-test-home"
    private static let auditDir = "/tmp/vetro-test-home/Library/Application Support/uk.co.comonad.vetro.host/care-audit"

    @Test(
        "Uninstall policy refuses Vetro, open, system and linked bundles [control:care-policy-uninstall]",
        arguments: Self.uninstallPolicyCases
    )
    func uninstallVerdictEnforcesBundleSafety(candidate: UninstallCandidate, expected: CareVerdict) {
        #expect(CarePolicy.uninstallVerdict(candidate) == expected)
    }

    @Test("The ledger gives only the newest preview of its Session, and only one time")
    func ledgerGivesOnlyTheNewestPreview() {
        var ledger = CarePreviewLedger()
        let session = UUID()
        let old = CarePreview(previewID: UUID(), sessionID: session, kind: .cleanup(scanID: UUID(), [.trash: []]))
        let scanID = UUID()
        let new = CarePreview(previewID: UUID(), sessionID: session, kind: .cleanup(scanID: scanID, [.simulators: []]))
        let now = ContinuousClock.now
        ledger.record(old, at: now)
        ledger.record(new, at: now)

        #expect(ledger.confirmCleanup(previewID: old.previewID, sessionID: session, at: now) == nil)
        #expect(ledger.confirmCleanup(previewID: new.previewID, sessionID: UUID(), at: now) == nil)
        #expect(ledger.confirmUninstall(previewID: new.previewID, sessionID: session, at: now) == nil)
        #expect(ledger.confirmCleanup(previewID: new.previewID, sessionID: session, at: now) == [.simulators: []])
        #expect(ledger.confirmCleanup(previewID: new.previewID, sessionID: session, at: now) == nil)

        ledger.record(new, at: now)
        #expect(ledger.cancelCleanup(scanID: UUID(), sessionID: session) == nil)
        #expect(ledger.cancelCleanup(scanID: scanID, sessionID: session) == new)
        #expect(ledger.latestPreview(of: .freeUpSpace) == nil)
    }

    @Test("A preview of Remove App does not end the list of Free Up Space [control:care-preview-pages]")
    func eachPageHasItsOwnPreview() throws {
        let (session, now) = (UUID(), ContinuousClock.now)
        let list = CarePreview(previewID: UUID(), sessionID: session, kind: .cleanup(scanID: UUID(), [.trash: []]))
        let identity = CareFileIdentity(device: 1, inode: 2)
        let app = CarePreview(previewID: UUID(), sessionID: session, kind: .uninstall(CareUninstallTargetItem(
            appName: "Demo",
            bundleID: "org.example.demo",
            bundlePath: "/Applications/Demo.app",
            bundleIdentity: identity,
            rootPath: "/Applications",
            rootIdentity: identity,
            bundleSizeBytes: 1
        )))
        var ledger = CarePreviewLedger()
        ledger.record(list, at: now)
        ledger.record(app, at: now)
        #expect(ledger.confirmCleanup(previewID: list.previewID, sessionID: session, at: now) == [.trash: []])
        #expect(ledger.confirmUninstall(previewID: app.previewID, sessionID: session, at: now) != nil)

        let gate = HostCareAuthorityGate()
        gate.arm(sessionID: session)
        let grant = try #require(gate.captureConfirmGrant(for: session))
        let scan = gate.bumpPreviewEpoch(of: .freeUpSpace)
        let first = gate.bumpPreviewEpoch(of: .removeApp)
        gate.bumpPreviewEpoch(of: .removeApp)
        #expect(gate.revocationStatus(for: grant, expectedEpoch: scan) == nil)
        #expect(gate.revocationStatus(for: grant, expectedEpoch: first) == .refusedStalePreview)
        gate.disarm(ifMatching: session)
        #expect(!gate.isCurrent(scan))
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
