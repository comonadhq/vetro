import CapturePipeline
import CoreProtocol
import CryptoNoise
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
        #expect(!FileManager.default.fileExists(atPath: fixture.sketchApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.trashDir.appendingPathComponent("Sketch.app").path))
        #expect(FileManager.default.fileExists(atPath: fixture.otherApp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.documentFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.containerFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))
        #expect(auditLog.readEntries().count == 5)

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
}

private final class MutableRunningAppsPort: RunningApplicationsPort {
    private let runningIDs = Mutex<Set<String>>([])

    func markRunning(bundleID: String) {
        runningIDs.withLock { _ = $0.insert(bundleID.lowercased()) }
    }

    func isBundleRunning(bundleID: String?, bundlePath _: String) -> Bool {
        guard let bundleID else { return false }
        return runningIDs.withLock { $0.contains(bundleID.lowercased()) }
    }
}

private struct TempAppsFixture {
    let homeDir: URL
    let appsDir: URL
    let trashDir: URL
    let auditDir: URL
    let sketchApp: URL
    let otherApp: URL
    let runningApp: URL
    let vetroHostApp: URL
    let symlinkApp: URL
    let documentFile: URL
    let containerFile: URL
    let cacheFile: URL

    func cleanup() {
        try? FileManager.default.removeItem(at: homeDir)
    }
}

private extension HostUninstallTests {
    func makeTempAppsFixture() throws -> TempAppsFixture {
        let fm = FileManager.default
        let rawHomeDir = fm.temporaryDirectory
            .appendingPathComponent("vetro-apps-home-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rawHomeDir, withIntermediateDirectories: true)
        let homeDir = URL(fileURLWithPath: CareFiles.canonicalRealPath(rawHomeDir.path), isDirectory: true)
        let appsDir = homeDir.appendingPathComponent("Applications", isDirectory: true)
        let trashDir = homeDir.appendingPathComponent(".Trash", isDirectory: true)
        let auditDir = homeDir.appendingPathComponent(
            "Library/Application Support/uk.co.comonad.vetro.host/care-audit",
            isDirectory: true
        )
        let dataFiles = try createPreservedUserData(in: homeDir)
        try fm.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: auditDir, withIntermediateDirectories: true)
        let sketchApp = try createDummyApp(in: appsDir, name: "Sketch", bundleID: "com.bohemiancoding.sketch3")
        let otherApp = try createDummyApp(in: appsDir, name: "OtherTool", bundleID: "org.example.other")
        let runningApp = try createDummyApp(in: appsDir, name: "RunningApp", bundleID: "org.example.running")
        let vetroHostApp = try createDummyApp(
            in: appsDir,
            folderName: "VetroHost.app",
            name: "Vetro Host",
            bundleID: "uk.co.comonad.vetro.host"
        )
        let symlinkApp = appsDir.appendingPathComponent("LinkedApp.app")
        try fm.createSymbolicLink(at: symlinkApp, withDestinationURL: sketchApp)
        return TempAppsFixture(
            homeDir: homeDir,
            appsDir: appsDir,
            trashDir: trashDir,
            auditDir: auditDir,
            sketchApp: sketchApp,
            otherApp: otherApp,
            runningApp: runningApp,
            vetroHostApp: vetroHostApp,
            symlinkApp: symlinkApp,
            documentFile: dataFiles.document,
            containerFile: dataFiles.container,
            cacheFile: dataFiles.cache
        )
    }

    struct PreservedUserDataFiles {
        let document: URL
        let container: URL
        let cache: URL
    }

    func createPreservedUserData(in homeDir: URL) throws -> PreservedUserDataFiles {
        let fm = FileManager.default
        let docsDir = homeDir.appendingPathComponent("Documents", isDirectory: true)
        let containersDir = homeDir.appendingPathComponent(
            "Library/Containers/com.bohemiancoding.sketch3",
            isDirectory: true
        )
        let cachesDir = homeDir.appendingPathComponent(
            "Library/Caches/com.bohemiancoding.sketch3",
            isDirectory: true
        )
        for dir in [docsDir, containersDir, cachesDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let document = docsDir.appendingPathComponent("design.sketch")
        let container = containersDir.appendingPathComponent("state.plist")
        let cache = cachesDir.appendingPathComponent("thumb.cache")
        try Data("user sketch doc".utf8).write(to: document)
        try Data("container state".utf8).write(to: container)
        try Data("cache".utf8).write(to: cache)
        return PreservedUserDataFiles(document: document, container: container, cache: cache)
    }

    func createDummyApp(
        in directory: URL,
        folderName: String? = nil,
        name: String,
        bundleID: String
    ) throws -> URL {
        let appURL = directory.appendingPathComponent(folderName ?? "\(name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleDisplayName": name,
            "CFBundleIdentifier": bundleID,
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "AppBinary"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 0xAB, count: 4096).write(to: macOS.appendingPathComponent("AppBinary"))
        return appURL
    }

    func makeUninstallController(
        fixture: TempAppsFixture,
        auditLog: any CareAuditLogging,
        runningApps: any RunningApplicationsPort
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(
                homeDirectoryPath: fixture.homeDir.path,
                allowedApplicationRoots: [fixture.appsDir.path],
                hostBundleID: "uk.co.comonad.vetro.host",
                hostBundlePath: fixture.vetroHostApp.path,
                filePort: CareFiles(trashDirectoryOverride: fixture.trashDir),
                runningAppsPort: runningApps,
                auditLog: auditLog
            )
        )
    }

    func startPairedSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
        try await controller.startHosting(port: 0)
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    func requestUninstallPreview(path: String, on client: ClientQuicTransport) async throws -> UninstallPreviewPayload {
        try await sendControl(.requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: path)), on: client)
        return try await receiveUninstallPreview(on: client)
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func receiveAppList(on client: ClientQuicTransport) async throws -> CareAppList {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .careAppList(list) = try? ControlMessage.decode(frame.payload) {
                return list
            }
        }
        Issue.record("Timed out waiting for careAppList")
        return try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
    }

    func receiveUninstallPreview(on client: ClientQuicTransport) async throws -> UninstallPreviewPayload {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .carePreview(.uninstall(payload)) = try? ControlMessage.decode(frame.payload) {
                return payload
            }
        }
        Issue.record("Timed out waiting for uninstall preview")
        return try UninstallPreviewPayload(
            requestID: UUID(),
            previewID: UUID(),
            appName: "Missing",
            bundleID: nil,
            bundlePath: "/Applications/Missing.app",
            bundleSizeBytes: 0
        )
    }

    func receiveCareActionResult(on client: ClientQuicTransport) async throws -> CareActionResult {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .careActionResult(result) = try? ControlMessage.decode(frame.payload) {
                return result
            }
        }
        Issue.record("Timed out waiting for careActionResult")
        return try CareActionResult(requestID: UUID(), previewID: nil, action: .uninstallConfirm, status: .failed)
    }
}
