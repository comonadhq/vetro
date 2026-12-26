import CoreProtocol
import Darwin
import Foundation
import Testing
@testable import VetroHost

extension HostUninstallTests {
    @Test("Symlink parent above Trash directory is refused without following")
    func symlinkParentAboveTrashDirectoryIsRefusedWithoutFollowing() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let realParent = fixture.homeDir.appendingPathComponent("RealTrashParent", isDirectory: true)
        let realTrash = realParent.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: realTrash, withIntermediateDirectories: true)

        let linkParent = fixture.homeDir.appendingPathComponent("LinkTrashParent")
        try FileManager.default.createSymbolicLink(at: linkParent, withDestinationURL: realParent)
        let trashThroughSymlinkParent = linkParent.appendingPathComponent(".Trash", isDirectory: true)

        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(trashDirectoryOverride: trashThroughSymlinkParent)
        let result = files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "com.bohemiancoding.sketch3")
        )
        if case let .failure(error) = result, error.reason == .symlink {
        } else {
            Issue.record("Expected .failure(.symlink), got \(result)")
        }
        #expect(FileManager.default.fileExists(atPath: targetPath))
        #expect(!FileManager.default.fileExists(atPath: realTrash.appendingPathComponent("Sketch.app").path))
    }

    @Test("Symlink home directory is refused without following during Trash lookup")
    func symlinkHomeDirectoryIsRefusedWithoutFollowing() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let realHome = fixture.homeDir.appendingPathComponent("RealHome", isDirectory: true)
        let realTrash = realHome.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: realTrash, withIntermediateDirectories: true)

        let linkHome = fixture.homeDir.appendingPathComponent("LinkHome")
        try FileManager.default.createSymbolicLink(at: linkHome, withDestinationURL: realHome)

        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(homeDirectoryPath: linkHome.path)
        let result = files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "com.bohemiancoding.sketch3")
        )
        if case let .failure(error) = result, error.reason == .symlink {
        } else {
            Issue.record("Expected .failure(.symlink), got \(result)")
        }
        #expect(FileManager.default.fileExists(atPath: targetPath))
        #expect(!FileManager.default.fileExists(atPath: realTrash.appendingPathComponent("Sketch.app").path))
    }

    @Test("Separate volume selects verified .Trashes/<uid> from source descriptor and refuses symlink .Trashes")
    func separateVolumeUsesVerifiedVolumeTrashesAndRefusesSymlinkTrashes() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default

        let volumeRoot = fixture.homeDir.appendingPathComponent("MountedVolume", isDirectory: true)
        let volumeTrashes = volumeRoot.appendingPathComponent(".Trashes", isDirectory: true)
        try fm.createDirectory(at: volumeTrashes, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o300], ofItemAtPath: volumeTrashes.path)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: volumeTrashes.path)
        }

        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let volumeFiles = CareFiles(
            homeDirectoryPath: "/dev",
            volumeMountPathForDescriptor: { _ in volumeRoot.path }
        )
        let trashedURL = try volumeFiles.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "com.bohemiancoding.sketch3")
        ).get()
        let expectedDir = volumeTrashes.appendingPathComponent(String(geteuid()), isDirectory: true)
        #expect(trashedURL.deletingLastPathComponent().path == expectedDir.path)
        #expect(fm.fileExists(atPath: trashedURL.path))
        #expect(!fm.fileExists(atPath: targetPath))

        let dirFD = try CareFiles.openDirectoryNoFollow(at: fixture.appsDir.path).get()
        defer { close(dirFD) }
        let realMountPath = try #require(CareFiles.mountPath(forOpenDescriptor: dirFD))
        var dirStat = stat()
        var mountStat = stat()
        #expect(fstat(dirFD, &dirStat) == 0)
        #expect(stat(realMountPath, &mountStat) == 0)
        #expect(dirStat.st_dev == mountStat.st_dev)
    }

    @Test("Separate volume refuses symlink .Trashes without following")
    func separateVolumeRefusesSymlinkTrashes() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default

        let linkVolumeRoot = fixture.homeDir.appendingPathComponent("SymlinkTrashVolume", isDirectory: true)
        let decoyTrashes = fixture.homeDir.appendingPathComponent("DecoyTrashes", isDirectory: true)
        try fm.createDirectory(at: linkVolumeRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: decoyTrashes, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: linkVolumeRoot.appendingPathComponent(".Trashes"),
            withDestinationURL: decoyTrashes
        )

        let rootPath = fixture.appsDir.path
        let otherPath = fixture.otherApp.path
        let otherAttrs = try CareFiles().attributes(at: otherPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))
        let symlinkVolumeFiles = CareFiles(
            homeDirectoryPath: "/dev",
            volumeMountPathForDescriptor: { _ in linkVolumeRoot.path }
        )
        let symlinkResult = symlinkVolumeFiles.trash(
            at: otherPath,
            expectedIdentity: otherAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "org.example.other")
        )
        if case let .failure(error) = symlinkResult, error.reason == .symlink {
        } else {
            Issue.record("Expected .failure(.symlink), got \(symlinkResult)")
        }
        #expect(fm.fileExists(atPath: otherPath))
    }

    @Test("Bare .app bundle is denied by policy and collision naming preserves .app suffix")
    func bareDotAppIsDeniedAndCollisionNamingPreservesAppSuffix() {
        let verdict = CarePolicy.uninstallVerdict(UninstallCandidate(
            homeDirectoryPath: "/Users/tester",
            allowedApplicationRoots: ["/Applications"],
            bundlePath: "/Applications/.app",
            resolvedPath: "/Applications/.app",
            bundleID: "org.example.dotapp",
            hostBundleID: "uk.co.comonad.vetro.host",
            hostBundlePath: "/Applications/VetroHost.app",
            isDirectory: true,
            isAppBundle: true,
            isSymlink: false,
            hasSymlinkAncestor: false,
            isRestricted: false,
            isRunning: false,
            isWritable: true
        ))
        #expect(verdict == .deny(.notAppBundle))

        let collided = CareFiles.makeBoundedTrashCollisionName(for: ".app", suffix: "12345678")
        #expect(collided.lowercased().hasSuffix(".app"))
        #expect(!collided.hasPrefix("."))
        #expect(collided.utf8.count <= 240)
    }

    @Test("CFBundleExecutable with slash byte and combining mark is rejected")
    func executableWithSlashByteAndCombiningMarkIsRejected() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let badApp = fixture.appsDir.appendingPathComponent("SlashMark.app", isDirectory: true)
        let subDir = badApp.appendingPathComponent("Contents/MacOS/sub", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        let execLeaf = "\u{0301}App"
        let execURL = subDir.appendingPathComponent(execLeaf)
        try Data("#!/bin/sh\n".utf8).write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        let plist: [String: Any] = [
            "CFBundleName": "SlashMark",
            "CFBundleIdentifier": "org.example.slashmark",
            "CFBundleExecutable": "sub/\(execLeaf)",
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: badApp.appendingPathComponent("Contents/Info.plist"))

        let meta = CareFiles().readAppBundleMetadata(at: badApp.path)
        #expect(!meta.isValidAppBundle)
    }

    @Test("Trash rename still reports success when descriptor path lookup returns nil")
    func trashRenameReportsSuccessWhenDescriptorPathLookupReturnsNil() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(
            trashDirectoryOverride: fixture.trashDir,
            pathForDescriptor: { _ in nil }
        )
        let trashedURL = try files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "com.bohemiancoding.sketch3")
        ).get()
        #expect(trashedURL.path == fixture.trashDir.appendingPathComponent("Sketch.app").path)
        #expect(FileManager.default.fileExists(atPath: trashedURL.path))
        #expect(!FileManager.default.fileExists(atPath: targetPath))
    }

    @Test("Nested app parent moved outside Applications before staging prevents trashing")
    func nestedAppParentMovedOutsideApplicationsBeforeStagingPreventsTrashing() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let nestedDir = fixture.appsDir.appendingPathComponent("MovableVendor", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let nestedApp = try createDummyApp(in: nestedDir, name: "VendorTool", bundleID: "org.example.vendortool")
        let movedOutside = fixture.homeDir.appendingPathComponent("Documents/MovedVendor", isDirectory: true)

        let targetPath = nestedApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(
            trashDirectoryOverride: fixture.trashDir,
            onBeforeTrashStage: {
                try? FileManager.default.moveItem(at: nestedDir, to: movedOutside)
            }
        )
        let result = files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "org.example.vendortool")
        )
        if case let .failure(error) = result, error.reason == .outsideAllowlist {
        } else {
            Issue.record("Expected .failure(.outsideAllowlist), got \(result)")
        }
        #expect(fm.fileExists(atPath: movedOutside.appendingPathComponent("VendorTool.app").path))
    }

    @Test("Parent directory moved outside Applications before Trash collision retry refuses and restores")
    func parentMoveOutsideApplicationsBeforeTrashCollisionRetryRefusesAndRestores() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let nestedDir = fixture.appsDir.appendingPathComponent("RetryVendor", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let nestedApp = try createDummyApp(in: nestedDir, name: "RetryTool", bundleID: "org.example.retrytool")
        try fm.createDirectory(
            at: fixture.trashDir.appendingPathComponent("RetryTool.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        let movedOutside = fixture.homeDir.appendingPathComponent("Documents/MovedRetryVendor", isDirectory: true)

        let targetPath = nestedApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(
            trashDirectoryOverride: fixture.trashDir,
            onBeforeTrashCollisionRetry: {
                try? FileManager.default.moveItem(at: nestedDir, to: movedOutside)
            }
        )
        let result = files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "org.example.retrytool")
        )
        if case let .failure(error) = result, error.reason == .outsideAllowlist {
        } else {
            Issue.record("Expected .failure(.outsideAllowlist), got \(result)")
        }
        #expect(fm.fileExists(atPath: movedOutside.appendingPathComponent("RetryTool.app").path))
        #expect(try fm.contentsOfDirectory(atPath: fixture.trashDir.path) == ["RetryTool.app"])
    }
}
