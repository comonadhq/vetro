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

@Suite("Host App Uninstall Preview, Trash Confirm, and D11 Refusal Tests")
@MainActor
struct HostUninstallTests {
    @Test(
        "Uninstall previews one bundle, trashes only it, and keeps user data [control:host-uninstall-lifecycle]"
    )
    func uninstallPreviewsAndTrashesOnlyConfirmedAppBundle() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let runningApps = StubRunningApplicationsPort(runningBundleIDs: ["org.example.running"])
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: auditLog,
            runningApps: runningApps
        )
        let client = try await startPairedSession(on: controller)

        let listReq = UUID()
        try await sendControl(.listCareApps(requestID: listReq), on: client)
        let appList = try await receiveAppList(on: client)
        #expect(appList.requestID == listReq)
        #expect(appList.apps.contains { $0.name == "Sketch" && $0.isRemovable })
        #expect(appList.apps.contains { $0.name == "RunningApp" && $0.denialReason == .runningApp })
        #expect(appList.apps.contains { $0.name == "Vetro Host" && $0.denialReason == .vetroHostProtected })

        let preview1 = try await requestUninstallPreview(path: fixture.otherApp.path, on: client)
        let preview2 = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)
        #expect(preview1.appName == "OtherTool")
        #expect(preview2.appName == "Sketch")
        #expect(preview2.bundlePath == fixture.sketchApp.path)
        #expect(preview2.bundleSizeBytes > 0)
        #expect(preview2.preservedData == [.documents, .containers, .caches])
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))

        try await sendControl(.confirmCarePreview(requestID: UUID(), previewID: preview1.previewID), on: client)
        let staleResult = try await receiveCareActionResult(on: client)
        #expect(staleResult.status == .refusedStalePreview)
        #expect(FileManager.default.fileExists(atPath: fixture.otherApp.path))

        let confirmReq = UUID()
        try await sendControl(.confirmCarePreview(requestID: confirmReq, previewID: preview2.previewID), on: client)
        let confirmResult = try await receiveCareActionResult(on: client)
        #expect(confirmResult.requestID == confirmReq)
        #expect(confirmResult.status == .done)
        #expect(confirmResult.removedCount == 1)
        #expect(confirmResult.freedBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("Sketch.app").path))
        #expect(FileManager.default.fileExists(atPath: fixture.otherApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.documentFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.containerFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))
        let entries = auditLog.readEntries()
        #expect(entries.count == 6)
        #expect(entries.contains(where: { $0.action == "uninstall_confirm" && $0.result == "started" }))

        await client.close()
        await controller.stopHosting()
    }

    @Test("D11 refusals, cancel, and view-only move 0 bundles and write 1 audit entry each")
    func d11RefusalsCancelAndViewOnlyMoveNothing() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let runningApps = StubRunningApplicationsPort(runningBundleIDs: ["org.example.running"])
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: auditLog,
            runningApps: runningApps
        )
        let client = try await startPairedSession(on: controller)

        let refusalCases: [(String, CareActionStatus)] = [
            (fixture.vetroHostApp.path, .refusedVetroHost),
            (fixture.runningApp.path, .refusedRunningApp),
            ("/System/Applications/Safari.app", .refusedProtected),
            (fixture.symlinkApp.path, .refusedPolicy)
        ]
        for (path, expectedStatus) in refusalCases {
            try await sendControl(
                .requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: path)),
                on: client
            )
            let result = try await receiveCareActionResult(on: client)
            #expect(result.status == expectedStatus)
        }

        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)
        try await sendControl(.cancelCarePreview(requestID: UUID(), previewID: preview.previewID), on: client)
        let cancelResult = try await receiveCareActionResult(on: client)
        #expect(cancelResult.status == .cancelled)
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))

        await controller.setViewOnly(true)
        try await sendControl(
            .requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: fixture.sketchApp.path)),
            on: client
        )
        let viewOnlyResult = try await receiveCareActionResult(on: client)
        #expect(viewOnlyResult.status == .refusedViewOnly)

        #expect(FileManager.default.fileExists(atPath: fixture.vetroHostApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.runningApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(auditLog.readEntries().count == refusalCases.count + 3)

        await client.close()
        await controller.stopHosting()
    }

    @Test("App launched between preview and confirm is refused at delete time and stays intact")
    func appStartedAfterPreviewIsRefusedAtConfirmTime() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let runningApps = MutableRunningAppsPort()
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: auditLog,
            runningApps: runningApps
        )
        let client = try await startPairedSession(on: controller)

        let preview = try await requestUninstallPreview(path: fixture.sketchApp.path, on: client)
        runningApps.markRunning(bundleID: "com.bohemiancoding.sketch3")

        try await sendControl(.confirmCarePreview(requestID: UUID(), previewID: preview.previewID), on: client)
        let result = try await receiveCareActionResult(on: client)
        #expect(result.status == .refusedRunningApp)
        #expect(result.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("Sketch.app").path))

        await client.close()
        await controller.stopHosting()
    }

    @Test("Symlinked Applications folder is rejected and its destination cannot be previewed or trashed")
    func symlinkedApplicationsRootIsRejected() throws {
        let fm = FileManager.default
        let rawHome = fm.temporaryDirectory.appendingPathComponent(
            "vetro-symapp-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: rawHome, withIntermediateDirectories: true)
        let home = URL(fileURLWithPath: CareFiles.canonicalRealPath(rawHome.path), isDirectory: true)
        defer { try? fm.removeItem(at: home) }

        let docs = home.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        let docApp = try createDummyApp(in: docs, name: "SecretApp", bundleID: "org.example.secret")
        let symApps = home.appendingPathComponent("Applications")
        try fm.createSymbolicLink(at: symApps, withDestinationURL: docs)

        let uninstall = HostUninstall(
            homeDirectoryPath: home.path,
            allowedApplicationRoots: [symApps.path],
            files: CareFiles(trashDirectoryOverride: home.appendingPathComponent(".Trash")),
            runningApps: StubRunningApplicationsPort()
        )
        let list = uninstall.listInstalledApps(requestID: UUID())
        #expect(list.apps.isEmpty)

        let previewViaLink = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: symApps.appendingPathComponent("SecretApp.app").path
        )
        let previewViaTarget = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: docApp.path
        )
        var linkRefused = false
        if case .failure = previewViaLink { linkRefused = true }
        var targetRefused = false
        if case .failure = previewViaTarget { targetRefused = true }
        #expect(linkRefused)
        #expect(targetRefused)
    }

    @Test("Plain folders ending in .app and Apple-owned apps outside /System are refused")
    func plainDotAppFolderAndAppleOwnedAppAreRefused() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let plainFolder = fixture.appsDir.appendingPathComponent("JustAFolder.app", isDirectory: true)
        try FileManager.default.createDirectory(at: plainFolder, withIntermediateDirectories: true)
        let appleApp = try createDummyApp(in: fixture.appsDir, name: "Pages", bundleID: "com.apple.iWork.Pages")

        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )
        let plainResult = uninstall.buildPreview(requestID: UUID(), sessionID: UUID(), bundlePath: plainFolder.path)
        let appleResult = uninstall.buildPreview(requestID: UUID(), sessionID: UUID(), bundlePath: appleApp.path)

        var plainDenied = false
        if case let .failure(refusal) = plainResult, refusal.reason == .notAppBundle {
            plainDenied = true
        }
        var appleDenied = false
        if case let .failure(refusal) = appleResult, refusal.reason == .restrictedBundle {
            appleDenied = true
        }
        #expect(plainDenied)
        #expect(appleDenied)
    }

    @Test("App replaced at the same path between preview and confirm is refused and stays intact")
    func replacedBundleAtSamePathIsRefusedAtConfirmTime() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort()
        )
        let previewResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.sketchApp.path
        )
        guard case let .success(previewOutcome) = previewResult,
              case let .uninstall(target) = previewOutcome.preview.kind
        else {
            Issue.record("Expected uninstall preview success")
            return
        }

        try FileManager.default.removeItem(at: fixture.sketchApp)
        _ = try createDummyApp(
            in: fixture.appsDir,
            folderName: "Sketch.app",
            name: "ReplacementApp",
            bundleID: "org.example.replacement"
        )

        let confirmOutcome = uninstall.confirm(
            target: target,
            requestID: UUID(),
            previewID: previewOutcome.payload.previewID
        )
        #expect(confirmOutcome.result.status == .refusedPolicy)
        #expect(confirmOutcome.result.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("Sketch.app").path))
    }

    @Test("Uninstall preview marks partial size estimate when walk time limit is reached")
    func uninstallPreviewMarksPartialSizeOnTimeout() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }

        let base = ContinuousClock.now
        let tick = Mutex<Int>(0)
        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: StubRunningApplicationsPort(),
            walkTimeLimit: .seconds(5),
            now: {
                let step = tick.withLock { current -> Int in
                    current += 1
                    return current
                }
                return step <= 6 ? base : base + .seconds(6)
            }
        )
        let previewResult = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.sketchApp.path
        )
        guard case let .success(outcome) = previewResult else {
            Issue.record("Expected uninstall preview with partial size flag")
            return
        }
        #expect(outcome.payload.isSizeEstimatePartial == true)
        #expect(outcome.payload.partialSizeReason == .timeLimit)
    }

    @Test("App folder without a regular executable binary in Contents/MacOS is refused")
    func bundleWithoutRegularExecutableIsRefused() throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default

        let noBinApp = fixture.appsDir.appendingPathComponent("NoBinary.app", isDirectory: true)
        let noBinContents = noBinApp.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: noBinContents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleDisplayName": "NoBinary",
            "CFBundleIdentifier": "org.example.nobinary",
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "MissingBin"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: noBinContents.appendingPathComponent("Info.plist"))

        let symBinApp = fixture.appsDir.appendingPathComponent("SymBinary.app", isDirectory: true)
        let symBinMacOS = symBinApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: symBinMacOS, withIntermediateDirectories: true)
        try plistData.write(to: symBinApp.appendingPathComponent("Contents/Info.plist"))
        try fm.createSymbolicLink(
            at: symBinMacOS.appendingPathComponent("MissingBin"),
            withDestinationURL: URL(fileURLWithPath: "/bin/sh")
        )

        let files = CareFiles()
        #expect(files.readAppBundleMetadata(at: noBinApp.path).isValidAppBundle == false)
        #expect(files.readAppBundleMetadata(at: symBinApp.path).isValidAppBundle == false)
        #expect(files.readAppBundleMetadata(at: fixture.sketchApp.path).isValidAppBundle == true)
    }
}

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
        try await Task.sleep(for: .milliseconds(200))
        let completedInTime = finished.withLock { $0 }
        if !completedInTime {
            let unblocker = Darwin.open(plistPath, O_WRONLY | O_NONBLOCK)
            if unblocker >= 0 { Darwin.close(unblocker) }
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
        if case .failure(.disappeared) = result {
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
}
