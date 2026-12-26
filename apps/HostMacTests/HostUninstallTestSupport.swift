import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

final class MutableRunningAppsPort: RunningApplicationsPort {
    private let runningIDs = Mutex<Set<String>>([])

    func markRunning(bundleID: String) {
        runningIDs.withLock { _ = $0.insert(bundleID.lowercased()) }
    }

    func isBundleRunning(bundleID: String?, bundlePath _: String) -> Bool {
        guard let bundleID else { return false }
        return runningIDs.withLock { $0.contains(bundleID.lowercased()) }
    }
}

struct TempAppsFixture {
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

struct PreservedUserDataFiles {
    let document: URL
    let container: URL
    let cache: URL
}

extension HostUninstallTests {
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
            name: "Vetro for Mac",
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
        let binaryURL = macOS.appendingPathComponent("AppBinary")
        try Data(repeating: 0xAB, count: 4096).write(to: binaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)
        return appURL
    }

    func makeUninstallController(
        fixture: TempAppsFixture,
        auditLog: any CareAuditLogging,
        runningApps: any RunningApplicationsPort,
        power: UnlockTestPowerPort = UnlockTestPowerPort(initialLocked: false),
        filePort: (any CareFilePort)? = nil,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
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
            powerServices: HostPowerServices(powerControlPort: power, sleepObserver: InertSystemSleepObserver()),
            careServices: HostCareServices(
                homeDirectoryPath: fixture.homeDir.path,
                allowedApplicationRoots: [fixture.appsDir.path],
                hostBundleID: "uk.co.comonad.vetro.host",
                hostBundlePath: fixture.vetroHostApp.path,
                filePort: filePort ?? CareFiles(trashDirectoryOverride: fixture.trashDir),
                runningAppsPort: runningApps,
                auditLog: auditLog,
                clock: clock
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
               case let .carePreview(payload) = try? ControlMessage.decode(frame.payload) {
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
