import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

struct TempCleanupHomeFixture {
    let homeDir: URL
    let cachesDir: URL
    let logsDir: URL
    let auditDir: URL
    let cacheFile: URL
    let logFile: URL
    let documentFile: URL
    let appleCacheFile: URL
    let containerCacheFile: URL
    let lockedDir: URL

    func cleanup() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path)
        try? FileManager.default.removeItem(at: homeDir)
    }
}

final class GatedPreflightAuditLog: CareAuditLogging {
    let protectedDirectoryPath: String
    private let enteredSemaphore = DispatchSemaphore(value: 0)
    private let releaseSemaphore = DispatchSemaphore(value: 0)
    private let inner: InMemoryCareAuditLog

    init(protectedDirectoryPath: String) {
        self.protectedDirectoryPath = protectedDirectoryPath
        inner = InMemoryCareAuditLog(protectedDirectoryPath: protectedDirectoryPath)
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        if attempt.action == .care(.cleanupConfirm) || attempt.action == .care(.uninstallConfirm) {
            enteredSemaphore.signal()
            _ = releaseSemaphore.wait(timeout: .now() + .seconds(5))
        }
        return inner.reserveForConfirm(attempt)
    }

    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation: CareAuditReservationToken) -> Bool {
        inner.completeConfirm(attempt, reservation: reservation)
    }

    func waitUntilPreflightEntered() -> Bool {
        enteredSemaphore.wait(timeout: .now() + .seconds(3)) == .success
    }

    func releasePreflight() {
        releaseSemaphore.signal()
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        inner.record(attempt)
    }

    func snapshot() -> [CareAuditEntry] {
        inner.snapshot()
    }
}

enum HostCleanupTestSupport {
    static func makeTempHomeFixture() throws -> TempCleanupHomeFixture {
        let fm = FileManager.default
        let homeDir = fm.temporaryDirectory
            .appendingPathComponent("vetro-clean-home-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let cachesDir = homeDir.appendingPathComponent("Library/Caches", isDirectory: true)
        let logsDir = homeDir.appendingPathComponent("Library/Logs", isDirectory: true)
        let auditDir = homeDir.appendingPathComponent(
            "Library/Application Support/uk.co.comonad.vetro.host/care-audit",
            isDirectory: true
        )
        let docsDir = homeDir.appendingPathComponent("Documents", isDirectory: true)
        let appleDir = cachesDir.appendingPathComponent("com.apple.Safari", isDirectory: true)
        let containerDir = homeDir.appendingPathComponent(
            "Library/Containers/com.example/Data/Library/Caches",
            isDirectory: true
        )
        let toolCacheDir = cachesDir.appendingPathComponent("com.example.tool", isDirectory: true)
        let appLogDir = logsDir.appendingPathComponent("ExampleApp", isDirectory: true)
        let lockedDir = cachesDir.appendingPathComponent("com.example.locked", isDirectory: true)

        for dir in [cachesDir, logsDir, auditDir, docsDir, appleDir, containerDir, toolCacheDir, appLogDir, lockedDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let cacheFile = toolCacheDir.appendingPathComponent("big.cache")
        var secretPayload = Data("DO-NOT-LOG-SECRET-CACHE-BYTES".utf8)
        secretPayload.append(Data(repeating: 0x2A, count: 2048 - secretPayload.count))
        try secretPayload.write(to: cacheFile)

        let logFile = appLogDir.appendingPathComponent("run.log")
        try Data(repeating: 0x41, count: 512).write(to: logFile)

        let documentFile = docsDir.appendingPathComponent("important.txt")
        try Data("user document".utf8).write(to: documentFile)

        let appleCacheFile = appleDir.appendingPathComponent("safari.db")
        try Data("apple cache".utf8).write(to: appleCacheFile)

        let containerCacheFile = containerDir.appendingPathComponent("container.cache")
        try Data("container".utf8).write(to: containerCacheFile)

        let symlinkInCaches = toolCacheDir.appendingPathComponent("escape.link")
        try fm.createSymbolicLink(at: symlinkInCaches, withDestinationURL: documentFile)

        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedDir.path)

        return TempCleanupHomeFixture(
            homeDir: homeDir,
            cachesDir: cachesDir,
            logsDir: logsDir,
            auditDir: auditDir,
            cacheFile: cacheFile,
            logFile: logFile,
            documentFile: documentFile,
            appleCacheFile: appleCacheFile,
            containerCacheFile: containerCacheFile,
            lockedDir: lockedDir
        )
    }

    @MainActor
    static func makeCareController(
        homeDir: URL,
        auditLog: any CareAuditLogging,
        accessibilityTrusted: Bool = true
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: accessibilityTrusted),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(
                homeDirectoryPath: homeDir.path,
                allowedApplicationRoots: [homeDir.appendingPathComponent("Applications").path],
                filePort: CareFiles(trashDirectoryOverride: homeDir.appendingPathComponent(".Trash")),
                runningAppsPort: StubRunningApplicationsPort(),
                auditLog: auditLog,
                cleanupSystem: FakeCleanupSystem(homeDirectoryPath: homeDir.path)
            )
        )
    }

    @MainActor
    static func startPairedCareSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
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

    static func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
