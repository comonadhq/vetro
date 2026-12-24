import CapturePipeline
import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

extension HostUninstallTests {
    @Test("Metadata reader rejects a named pipe Info.plist immediately without blocking")
    func fifoInfoPlistDoesNotBlockMetadataRead() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let fifoApp = fixture.appsDir.appendingPathComponent("FifoPlist.app", isDirectory: true)
        let contents = fifoApp.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plistPath = contents.appendingPathComponent("Info.plist").path
        #expect(Darwin.mkfifo(plistPath, 0o600) == 0)

        let finished = Mutex(false)
        let task = Task.detached {
            let meta = CareFiles().readAppBundleMetadata(at: fifoApp.path)
            finished.withLock { $0 = true }
            return meta
        }
        try await waitUntilMain(timeout: .milliseconds(200)) { finished.withLock { $0 } }
        let completedInTime = finished.withLock { $0 }
        if !completedInTime {
            let unblocker = Darwin.open(plistPath, O_WRONLY | O_NONBLOCK)
            if unblocker >= 0 {
                Darwin.close(unblocker)
            }
        }
        let meta = await task.value
        #expect(completedInTime)
        #expect(meta.isValidAppBundle == false)

        let expiredMeta = CareFiles().readAppBundleMetadata(
            at: fixture.sketchApp.path,
            deadline: ContinuousClock.now - .seconds(1),
            now: { ContinuousClock.now }
        )
        #expect(expiredMeta.isValidAppBundle == false)
    }

    @Test("Concurrent bundle swap before Trash move is restored intact and refused")
    func concurrentBundleSwapBeforeTrashIsRestoredAndNotTrashed() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))
        let stagingReplacement = try createDummyApp(
            in: fixture.homeDir,
            folderName: "Replacement.app",
            name: "Replacement",
            bundleID: "org.example.replacement"
        )

        let files = CareFiles(
            trashDirectoryOverride: fixture.trashDir,
            onBeforeTrashStage: {
                let backup = fixture.homeDir.appendingPathComponent("OldSketch.app")
                _ = Darwin.rename(targetPath, backup.path)
                _ = Darwin.rename(stagingReplacement.path, targetPath)
            }
        )
        let result = files.trash(
            at: targetPath,
            expectedIdentity: initialAttrs.identity,
            withinRoot: rootPath,
            expectedRootIdentity: rootIdentity
        )
        if case let .failure(error) = result, error.reason == .disappeared {
        } else {
            Issue.record("Expected .failure(.disappeared), got \(result)")
        }
        #expect(FileManager.default.fileExists(atPath: targetPath))
        #expect(CareFiles().readAppBundleMetadata(at: targetPath).bundleID == "org.example.replacement")
        #expect(!FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("Sketch.app").path))
        let rootNames = try FileManager.default.contentsOfDirectory(atPath: rootPath)
        #expect(!rootNames.contains { $0.hasPrefix(".vetro-care-stage-") })
    }

    @Test("Paths outside verified Applications roots return outsideAllowlist without probing existence")
    func pathsOutsideVerifiedRootsDoNotRevealExistence() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )

        let existingOutside = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.documentFile.path
        )
        let missingOutside = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.homeDir.appendingPathComponent("Documents/definitely-missing.app").path
        )

        guard case let .failure(existingRefusal) = existingOutside,
              case let .failure(missingRefusal) = missingOutside
        else {
            Issue.record("Expected both outside paths to be refused")
            return
        }
        #expect(existingRefusal.status == .refusedPolicy)
        #expect(existingRefusal.reason == .outsideAllowlist)
        #expect(missingRefusal.status == .refusedPolicy)
        #expect(missingRefusal.reason == .outsideAllowlist)
    }

    @Test("Unreadable subfolder inside an app bundle marks the preview size estimate as partial")
    func unreadableBundleSubfolderMarksPartialSizeEstimate() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let lockedSubdir = fixture.sketchApp.appendingPathComponent("Contents/Resources/Private", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedSubdir, withIntermediateDirectories: true)
        try Data(repeating: 0xCC, count: 2048).write(to: lockedSubdir.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedSubdir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedSubdir.path)
        }

        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )
        let result = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.sketchApp.path
        )
        guard case let .success(outcome) = result else {
            Issue.record("Expected uninstall preview with unreadable subfolder")
            return
        }
        #expect(outcome.payload.isSizeEstimatePartial == true)
        #expect(outcome.payload.partialSizeReason == .unreadableEntries)
    }

    @Test("Stale uninstall confirm after ledger clears echoes uninstallConfirm action")
    func staleUninstallConfirmEchoesUninstallAction() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let auditLog = InMemoryCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: auditLog,
            runningApps: MutableRunningAppsPort()
        )
        let client = try await startPairedSession(on: controller)

        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)
        try await sendControl(
            .cancelCarePreview(requestID: UUID(), previewID: preview.previewID, kind: .uninstall),
            on: client
        )
        _ = try await receiveCareActionResult(on: client)

        let staleReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: staleReq, previewID: preview.previewID, kind: .uninstall),
            on: client
        )
        let staleResult = try await receiveCareActionResult(on: client)
        #expect(staleResult.requestID == staleReq)
        #expect(staleResult.action == .uninstallConfirm)
        #expect(staleResult.status == .refusedStalePreview)

        await client.close()
        await controller.stopHosting()
    }

    @Test("App bundle executable lookup rejects trimmed whitespace and embedded NUL bytes")
    func executableLookupRejectsWhitespaceAndEmbeddedNUL() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default

        func makeApp(folder: String, declaredExecutable: String, diskExecutable: String) throws -> URL {
            let appURL = fixture.appsDir.appendingPathComponent(folder, isDirectory: true)
            let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleDisplayName": folder,
                "CFBundleIdentifier": "org.example.\(folder.lowercased())",
                "CFBundlePackageType": "APPL",
                "CFBundleExecutable": declaredExecutable
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try data.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
            let binURL = macOSDir.appendingPathComponent(diskExecutable)
            try Data("#!/bin/sh\n".utf8).write(to: binURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)
            return appURL
        }

        let paddedApp = try makeApp(folder: "Padded.app", declaredExecutable: " Runner ", diskExecutable: "Runner")
        let nulApp = try makeApp(folder: "Nul.app", declaredExecutable: "Runner\0ignored", diskExecutable: "Runner")

        let files = CareFiles()
        #expect(files.readAppBundleMetadata(at: paddedApp.path).isValidAppBundle == false)
        #expect(files.readAppBundleMetadata(at: nulApp.path).isValidAppBundle == false)
    }

    @Test("Directory readdir errors propagate into partial bundle size instead of looking like EOF")
    func readdirErrorMarksDirectorySizeAsPartial() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let deadline = ContinuousClock.now + .seconds(5)

        let failingFiles = CareFiles(readDirectoryEntry: { _ in
            errno = EIO
            return nil
        })
        let failedSize = failingFiles.size(at: fixture.sketchApp.path, deadline: deadline, now: { ContinuousClock.now })
        #expect(failedSize.hadReadError == true)
        #expect(failedSize.partialReason == .unreadableEntries)

        errno = EIO
        let cleanSize = CareFiles().size(at: fixture.sketchApp.path, deadline: deadline, now: { ContinuousClock.now })
        #expect(cleanSize.hadReadError == false)
        #expect(cleanSize.partialReason == nil)
    }

    @Test("Metadata scan reaching the deadline reports walkTimedOut instead of notAppBundle")
    func metadataScanTimeoutReportsWalkTimedOut() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let start = ContinuousClock.now
        let ticks = Mutex(0)
        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort(),
            walkTimeLimit: .seconds(5),
            now: {
                let count = ticks.withLock { value -> Int in
                    value += 1
                    return value
                }
                return count <= 2 ? start : start + .seconds(10)
            }
        )

        let previewResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.sketchApp.path
        )
        guard case let .failure(refusal) = previewResult else {
            Issue.record("Expected walkTimedOut refusal, got \(previewResult)")
            return
        }
        #expect(refusal.reason == .walkTimedOut)
    }

    @Test("Intermediate symlink inside Applications returns symlink for both existing and missing targets")
    func symlinkAncestorInsideApplicationsReturnsSymlinkWithoutProbingOutside() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let outsideDir = fixture.homeDir.appendingPathComponent("OutsideVendor", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        _ = try createDummyApp(
            in: outsideDir,
            folderName: "Secret.app",
            name: "Secret",
            bundleID: "org.example.secret"
        )
        let linkDir = fixture.appsDir.appendingPathComponent("VendorLink")
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: outsideDir)

        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )
        let existingResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: linkDir.appendingPathComponent("Secret.app").path
        )
        let missingResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: linkDir.appendingPathComponent("Missing.app").path
        )
        guard case let .failure(existingRefusal) = existingResult,
              case let .failure(missingRefusal) = missingResult
        else {
            Issue.record("Expected both symlink-ancestor paths to fail")
            return
        }
        #expect(existingRefusal.reason == .symlink)
        #expect(missingRefusal.reason == .symlink)
    }

    @Test("App bundle inside an Applications subfolder passes preview and confirm Trash move")
    func nestedSubfolderAppPassesPreviewAndConfirmTrash() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let vendorDir = fixture.appsDir.appendingPathComponent("Vendor", isDirectory: true)
        try FileManager.default.createDirectory(at: vendorDir, withIntermediateDirectories: true)
        let nestedApp = try createDummyApp(
            in: vendorDir,
            folderName: "NestedTool.app",
            name: "NestedTool",
            bundleID: "org.example.nestedtool"
        )
        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )
        let previewResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: nestedApp.path
        )
        guard case let .success(previewOutcome) = previewResult,
              case let .uninstall(target) = previewOutcome.preview.kind
        else {
            Issue.record("Expected nested app preview to succeed, got \(previewResult)")
            return
        }
        let confirmOutcome = uninstall.confirm(
            target: target,
            requestID: UUID(),
            previewID: previewOutcome.preview.previewID
        )
        #expect(confirmOutcome.result.status == .done)
        #expect(confirmOutcome.result.removedCount == 1)
        #expect(!FileManager.default.fileExists(atPath: nestedApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("NestedTool.app").path))
    }

    @Test("Symlink Trash directory is refused and bundle is restored intact")
    func symlinkTrashDirectoryIsRefusedAndBundleStaysIntact() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let outsideDir = fixture.homeDir.appendingPathComponent("OutsideTrashTarget", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        let symlinkTrash = fixture.homeDir.appendingPathComponent("SymlinkTrash")
        try FileManager.default.createSymbolicLink(at: symlinkTrash, withDestinationURL: outsideDir)

        let targetPath = fixture.sketchApp.path
        let rootPath = fixture.appsDir.path
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: rootPath))

        let files = CareFiles(trashDirectoryOverride: symlinkTrash)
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
        #expect(!FileManager.default.fileExists(atPath: outsideDir.appendingPathComponent("Sketch.app").path))
    }

    @Test("Parent directory moved outside Applications before Trash rename refuses and restores both bundles")
    func parentMoveOutsideApplicationsBeforeTrashRenameRefusesAndRestores() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let vendorDir = fixture.appsDir.appendingPathComponent("Vendor", isDirectory: true)
        try FileManager.default.createDirectory(at: vendorDir, withIntermediateDirectories: true)
        let realApp = try createDummyApp(
            in: vendorDir,
            folderName: "Tool.app",
            name: "Tool",
            bundleID: "org.example.realtool"
        )
        let decoyVendor = fixture.homeDir.appendingPathComponent("DecoyVendor", isDirectory: true)
        try FileManager.default.createDirectory(at: decoyVendor, withIntermediateDirectories: true)
        _ = try createDummyApp(
            in: decoyVendor,
            folderName: "Tool.app",
            name: "Decoy",
            bundleID: "org.example.decoytool"
        )
        let movedVendor = fixture.homeDir.appendingPathComponent("MovedVendor", isDirectory: true)
        let initialAttrs = try CareFiles().attributes(at: realApp.path, withinRoot: fixture.appsDir.path).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: fixture.appsDir.path))

        let files = CareFiles(
            trashDirectoryOverride: fixture.trashDir,
            onBeforeTrashRename: {
                _ = Darwin.rename(vendorDir.path, movedVendor.path)
                _ = Darwin.rename(decoyVendor.path, vendorDir.path)
            }
        )
        let result = files.trash(
            at: realApp.path,
            expectedIdentity: initialAttrs.identity,
            withinRoot: fixture.appsDir.path,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "org.example.realtool")
        )
        if case let .failure(error) = result, error.reason == .outsideAllowlist {
        } else {
            Issue.record("Expected .failure(.outsideAllowlist), got \(result)")
        }
        let movedRealApp = movedVendor.appendingPathComponent("Tool.app", isDirectory: true)
        #expect(CareFiles().readAppBundleMetadata(at: movedRealApp.path).bundleID == "org.example.realtool")
        #expect(CareFiles().readAppBundleMetadata(at: realApp.path).bundleID == "org.example.decoytool")
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.trashDir.path).isEmpty)
    }

    @Test("Corrupt Info.plist does not mask an expired scan deadline")
    func corruptInfoPlistDoesNotMaskExpiredDeadline() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let badApp = fixture.appsDir.appendingPathComponent("Corrupt.app", isDirectory: true)
        let contents = badApp.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data("not-a-valid-plist".utf8).write(to: contents.appendingPathComponent("Info.plist"))

        let start = ContinuousClock.now
        let ticks = Mutex(0)
        let metadata = CareFiles().readAppBundleMetadata(
            at: badApp.path,
            deadline: start + .seconds(5),
            now: {
                let count = ticks.withLock { value -> Int in
                    value += 1
                    return value
                }
                return count <= 3 ? start : start + .seconds(10)
            }
        )
        #expect(metadata.didHitTimeLimit == true)
    }

    @Test("Trash collision with a near-NAME_MAX app bundle creates a bounded unique .app name")
    func trashCollisionWithLongAppNameStaysWithinNameMaxAndKeepsAppExtension() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let longAppName = String(repeating: "x", count: 248) + ".app"
        let longApp = try createDummyApp(
            in: fixture.appsDir,
            folderName: longAppName,
            name: "LongApp",
            bundleID: "org.example.longapp"
        )
        let existingTrashCollision = fixture.trashDir.appendingPathComponent(longAppName, isDirectory: true)
        try FileManager.default.createDirectory(at: existingTrashCollision, withIntermediateDirectories: true)

        let initialAttrs = try CareFiles().attributes(at: longApp.path, withinRoot: fixture.appsDir.path).get()
        let rootIdentity = try #require(CareFiles.verifiedDirectoryIdentity(at: fixture.appsDir.path))
        let trashedURL = try CareFiles(trashDirectoryOverride: fixture.trashDir).trash(
            at: longApp.path,
            expectedIdentity: initialAttrs.identity,
            withinRoot: fixture.appsDir.path,
            expectedRootIdentity: rootIdentity,
            item: .appBundle(bundleID: "org.example.longapp")
        ).get()

        let trashedName = trashedURL.lastPathComponent
        #expect(trashedName.hasSuffix(".app"))
        #expect(trashedName.utf8.count <= Int(NAME_MAX))
        #expect(CareFiles().readAppBundleMetadata(at: trashedURL.path).bundleID == "org.example.longapp")
    }
}
