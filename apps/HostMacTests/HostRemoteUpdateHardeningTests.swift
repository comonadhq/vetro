import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import NetworkAdapters
import Sparkle
import Synchronization
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Remote Update Round 6 Hardening", .serialized)
struct HostRemoteUpdateHardeningTests {
    @Test("Archive selector scans hidden entries and rejects hidden decoys or hidden-only targets")
    func archiveSelectorRejectsHiddenEntryAndHiddenOnlyArchives() throws {
        let tempRoot = try makeTempDir(tag: "s2-hidden")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(at: hostBundleURL, id: "uk.co.comonad.vetro.host", version: "1.0.0", build: "10000999")

        let hiddenExtract = tempRoot.appendingPathComponent("hidden-extract", isDirectory: true)
        try writeAppBundle(
            at: hiddenExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        try writeAppBundle(
            at: hiddenExtract.appendingPathComponent(".hidden/VetroHost.app", isDirectory: true),
            id: "com.evil.shadow",
            version: "1.0.2",
            build: "10001002"
        )
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: hiddenExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)

        let onlyHiddenExtract = tempRoot.appendingPathComponent("only-hidden", isDirectory: true)
        try writeAppBundle(
            at: onlyHiddenExtract.appendingPathComponent(".hidden/VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: onlyHiddenExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)
    }

    @Test("Archive selector rejects shallow NSBundle decoys and SUBundleName decoys")
    func archiveSelectorRejectsShallowNSBundleAndSUBundleNameDecoys() throws {
        let tempRoot = try makeTempDir(tag: "s2-shallow")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(
            at: hostBundleURL,
            id: "uk.co.comonad.vetro.host",
            version: "1.0.0",
            build: "10000999",
            extraInfo: ["SUBundleName": "Vetro"]
        )

        let shallowExtract = tempRoot.appendingPathComponent("shallow-extract", isDirectory: true)
        try writeAppBundle(
            at: shallowExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        let shallowDecoy = shallowExtract.appendingPathComponent("decoy", isDirectory: true)
        try FileManager.default.createDirectory(at: shallowDecoy, withIntermediateDirectories: true)
        let shallowPlist: [String: Any] = [
            "CFBundleIdentifier": "uk.co.comonad.vetro.host",
            "CFBundleShortVersionString": "1.0.2",
            "CFBundleVersion": "10001002"
        ]
        try PropertyListSerialization.data(fromPropertyList: shallowPlist, format: .xml, options: 0)
            .write(to: shallowDecoy.appendingPathComponent("Info.plist"))
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: shallowExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)

        let subNameExtract = tempRoot.appendingPathComponent("subname-extract", isDirectory: true)
        try writeAppBundle(
            at: subNameExtract.appendingPathComponent("VetroHost.app", isDirectory: true),
            id: "uk.co.comonad.vetro.host",
            version: "1.0.2",
            build: "10001002"
        )
        try Data("decoy-file".utf8).write(to: subNameExtract.appendingPathComponent("Vetro.app"))
        #expect(SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: subNameExtract,
            hostBundleURL: hostBundleURL,
            bundleIdentifier: "uk.co.comonad.vetro.host",
            expectedVersion: target
        ) == nil)
    }

    @Test(
        "Cancel invalidates queued progress behind a blocked send so stale progress never follows cancelled",
        .timeLimit(.minutes(1))
    )
    func cancelInvalidatesQueuedProgressBehindBlockedControlSend() async throws {
        let driver = ScriptedRemoteUpdateDriver()
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: driver, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        _ = try await receiveUpdateStatus(on: client) { $0.state == .checking }
        try driver.emitAvailable(HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Notes"))
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
        try await waitUntilMain { driver.installedTargets == [target] }

        let releaseBlockedSend = AsyncGate()
        host.remoteUpdate.eventSendTask = Task { @MainActor in
            await releaseBlockedSend.wait()
        }
        driver.emitEvent(.downloading(progressPercent: 50))
        driver.emitEvent(.extracting(progressPercent: 80))

        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.cancelHostUpdate.encode()))
        try await waitUntilMain { driver.cancelCalls == 1 }
        await releaseBlockedSend.open()

        let cancelled = try await receiveUpdateStatus(on: client) { $0.state == .failed(.cancelled) }
        #expect(cancelled.state == .failed(.cancelled))
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        let nextStatus = try await receiveUpdateStatus(on: client) { _ in true }
        #expect(nextStatus.state == .checking)
    }

    @Test(
        "Stale authorization resuming after cancel never clears a second install of the same build",
        .timeLimit(.minutes(1))
    )
    func staleAuthorizationResumingAfterCancelPreservesSecondInstallOfSameBuild() async throws {
        let updater = HardeningFakeUpdater()
        let secondPreflightHold = AsyncGate()
        let preflightCounter = Mutex(0)
        let preflight = GatedPreflightVerifier {
            let count = preflightCounter.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 2 {
                await secondPreflightHold.wait()
            }
        }
        let sparkle = makeSparkleController(updater: updater, preflight: preflight)
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkle, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let firstAuthEntered = AsyncGate()
        let firstAuthRelease = AsyncGate()
        let firstAuthCompleted = AsyncGate()
        let authCallCounter = Mutex(0)
        let originalBeforeRelaunch = sparkle.onBeforeRelaunch
        sparkle.onBeforeRelaunch = { attemptID, target in
            let callIndex = authCallCounter.withLock { value -> Int in
                value += 1
                return value
            }
            if callIndex == 1 {
                await firstAuthEntered.open()
                await firstAuthRelease.wait()
                let result = await originalBeforeRelaunch?(attemptID, target) ?? false
                await firstAuthCompleted.open()
                return result
            }
            return await originalBeforeRelaunch?(attemptID, target) ?? false
        }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startProbeAndInstall(client: client, sparkle: sparkle, target: target)
        await firstAuthEntered.wait()

        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.cancelHostUpdate.encode()))
        _ = try await receiveUpdateStatus(on: client) { $0.state == .failed(.cancelled) }

        try await startProbeAndInstall(client: client, sparkle: sparkle, target: target)
        try await waitUntilMain { preflightCounter.withLock { $0 } == 2 }
        let attempt2ID = try #require(host.remoteUpdate.attemptID)

        await firstAuthRelease.open()
        await firstAuthCompleted.wait()
        try await Task.sleep(for: .milliseconds(50))

        #expect(host.remoteUpdate.attemptID == attempt2ID)
        #expect(host.remoteUpdate.hasInstallRequest == true)
        #expect(sparkle.remotePhase == .preflightVerifying(expected: target))

        await secondPreflightHold.open()
        try await waitUntilMain { updater.checkForUpdatesInBackgroundCalls == 1 }
        #expect(host.remoteUpdate.isRelaunchCommitted == true)
    }

    @Test(
        "Sparkle staging reuses the single verified preflight archive over loopback instead of redownloading",
        .timeLimit(.minutes(1))
    )
    func sparkleDownloadUsesSingleVerifiedLoopbackPayloadWithNoSecondRemoteFetch() async throws {
        let tempRoot = try makeTempDir(tag: "s18-loopback")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let hostBundleURL = tempRoot.appendingPathComponent("VetroHost.app", isDirectory: true)
        try writeAppBundle(at: hostBundleURL, id: "uk.co.comonad.vetro.host", version: "1.0.0", build: "10000999")
        let zipURL = try makeZipForLoopbackTest(in: tempRoot, target: target)
        let zipBytes = try Data(contentsOf: zipURL)
        let key = Curve25519.Signing.PrivateKey()
        let updater = HardeningFakeUpdater()
        let preflight = SystemHostUpdateArchivePreflightVerifier(
            archiveDownloader: { _, destination, onProgress in
                onProgress(50)
                return (try? FileManager.default.copyItem(at: zipURL, to: destination)) != nil
            },
            codeSignatureChecker: { _, _, _ in true }
        )
        let sparkle = try makeSparkleController(
            updater: updater,
            preflight: preflight,
            hostBundle: #require(Bundle(url: hostBundleURL)),
            publicEDKeyBase64: key.publicKey.rawRepresentation.base64EncodedString()
        )
        sparkle.onBeforeRelaunch = { _, _ in true }
        let remoteURL = try #require(URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip"))
        #expect(sparkle.startRemoteCheck() == nil)
        try sparkle.handleProbedUpdateFound(candidate: SparkleUpdateCandidate(
            displayVersion: target.version,
            buildVersion: target.build,
            releaseNotesHTML: nil,
            installationType: "application",
            isInformationOnly: false,
            edSignatureBase64: key.signature(for: zipBytes).base64EncodedString(),
            fileURL: remoteURL
        ))
        sparkle.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(sparkle.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { updater.checkForUpdatesInBackgroundCalls == 1 }

        let dummyDriver = DualModeSparkleUserDriver(hostBundle: .main, userDefaults: nil)
        let dummyUpdater = SPUUpdater(
            hostBundle: .main, applicationBundle: .main, userDriver: dummyDriver, delegate: nil
        )
        let request = NSMutableURLRequest(url: remoteURL)
        sparkle.updater(dummyUpdater, willDownloadUpdate: SUAppcastItem.empty(), with: request)

        let rewrittenURL = try #require(request.url)
        #expect(rewrittenURL.host == "127.0.0.1")
        #expect(rewrittenURL != remoteURL)
        let (downloadedData, response) = try await URLSession.shared.data(from: rewrittenURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(downloadedData == zipBytes)

        let wrongTokenURL = try #require(URL(string: "http://127.0.0.1:\(rewrittenURL.port ?? 0)/wrong/update.zip"))
        let (_, wrongResponse) = try await URLSession.shared.data(from: wrongTokenURL)
        #expect((wrongResponse as? HTTPURLResponse)?.statusCode == 404)

        let stagedDir = sparkle.verifiedPreflightArchive?.stagingDirectoryURL
        #expect(sparkle.handleDownloadedUpdate(isDeltaUpdate: false) == true)
        #expect(sparkle.loopbackArchiveServer == nil)
        if let stagedDir {
            #expect(!FileManager.default.fileExists(atPath: stagedDir.path))
        }
    }
}

@MainActor
private final class HardeningFakeUpdater: SparkleUpdaterSessionDriving {
    var canCheckForUpdates = true
    var sessionInProgress = false
    var allowsAutomaticUpdates = true
    var automaticallyDownloadsUpdates = false
    private(set) var checkForUpdatesInBackgroundCalls = 0
    func checkForUpdates() {}
    func checkForUpdateInformation() {}
    func checkForUpdatesInBackground() {
        sessionInProgress = true
        checkForUpdatesInBackgroundCalls += 1
    }
}

private struct HardeningAllowAuthChecker: HostUpdateInstallAuthorizationChecking {
    func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool { false }
}

private struct HardeningValidSignatureVerifier: HostUpdateSignatureVerifying {
    func verifyStagedUpdate(_: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        .verified
    }
}

private struct GatedPreflightVerifier: HostUpdateArchivePreflightVerifying {
    let gate: @Sendable () async -> Void

    func downloadAndVerify(
        _: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome {
        onProgress(.downloading, 50)
        await gate()
        onProgress(.extracting, 100)
        return .verified(archiveSHA256: Data(repeating: 0x33, count: 32))
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}

private extension HostRemoteUpdateHardeningTests {
    func makeTempDir(tag: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-r6-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func writeAppBundle(
        at url: URL,
        id: String,
        version: String,
        build: String,
        extraInfo: [String: Any] = [:]
    ) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": id,
            "CFBundleName": "VetroHost",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        for (key, value) in extraInfo {
            plist[key] = value
        }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    func makeConnectedHost(
        driver: any HostRemoteUpdateDriving,
        auditLog: any CareAuditLogging,
        accessibilityChecker: StubAccessibilityChecker = StubAccessibilityChecker(trusted: true)
    ) async throws -> (HostSessionController, ClientQuicTransport) {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let host = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessibilityChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(auditLog: auditLog),
            remoteUpdateDriver: driver
        )
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }
        return (host, client)
    }

    func receiveUpdateStatus(
        on client: ClientQuicTransport,
        matching predicate: (HostUpdateStatusPayload) -> Bool
    ) async throws -> HostUpdateStatusPayload {
        for _ in 0 ..< 12 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .hostUpdateStatus(payload) = try ControlMessage.decode(frame.payload),
               predicate(payload) {
                return payload
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }

    func makeSparkleController(
        updater: HardeningFakeUpdater,
        preflight: any HostUpdateArchivePreflightVerifying,
        hostBundle: Bundle = .main,
        publicEDKeyBase64: String = Data(repeating: 0xAA, count: 32).base64EncodedString()
    ) -> SparkleHostUpdateController {
        let availability = HostUpdateAvailability.ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: publicEDKeyBase64
        )
        return SparkleHostUpdateController(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999"),
            availability: availability,
            defaultIncludesBeta: false,
            entitlementMode: .storeKitManaged,
            userDefaults: nil,
            hostBundle: hostBundle,
            authChecker: HardeningAllowAuthChecker(),
            signatureVerifier: HardeningValidSignatureVerifier(),
            preflightVerifier: preflight,
            updaterOverride: updater
        )
    }

    func startProbeAndInstall(
        client: ClientQuicTransport,
        sparkle: SparkleHostUpdateController,
        target: HostUpdateVersionInfo
    ) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        _ = try await receiveUpdateStatus(on: client) { $0.state == .checking }
        let candidate = SparkleUpdateCandidate(
            displayVersion: target.version,
            buildVersion: target.build,
            releaseNotesHTML: "<p>Notes</p>",
            installationType: "application",
            isInformationOnly: false,
            edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString(),
            fileURL: URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip")
        )
        sparkle.handleProbedUpdateFound(candidate: candidate)
        sparkle.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
    }

    func makeZipForLoopbackTest(in root: URL, target: HostUpdateVersionInfo) throws -> URL {
        let srcApp = root.appendingPathComponent("src/VetroHost.app", isDirectory: true)
        try writeAppBundle(at: srcApp, id: "uk.co.comonad.vetro.host", version: target.version, build: target.build)
        let zipURL = root.appendingPathComponent("VetroHost-\(target.version).zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", srcApp.path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)
        return zipURL
    }
}
