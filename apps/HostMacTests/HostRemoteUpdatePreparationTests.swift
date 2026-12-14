import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Sparkle
import Synchronization
import Testing
@testable import VetroHost

@MainActor
private final class PrepFakeSparkleUpdater: SparkleUpdaterSessionDriving {
    var canCheckForUpdates = true
    var sessionInProgress = false
    var allowsAutomaticUpdates = true
    var automaticallyDownloadsUpdates = false
    private(set) var checkForUpdatesCalls = 0
    private(set) var checkForUpdateInformationCalls = 0
    private(set) var checkForUpdatesInBackgroundCalls = 0

    func checkForUpdates() { checkForUpdatesCalls += 1 }
    func checkForUpdateInformation() { checkForUpdateInformationCalls += 1 }
    func checkForUpdatesInBackground() {
        sessionInProgress = true
        checkForUpdatesInBackgroundCalls += 1
    }
}

private struct PrepAuthChecker: HostUpdateInstallAuthorizationChecking {
    func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool { false }
}

private struct PrepSignatureVerifier: HostUpdateSignatureVerifying {
    let result: HostUpdateSignatureVerificationResult

    init(result: HostUpdateSignatureVerificationResult = .verified) {
        self.result = result
    }

    func verifyStagedUpdate(_: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        result
    }
}

private struct PrepPreflightVerifier: HostUpdateArchivePreflightVerifying {
    let beforeReturn: (@Sendable () -> Void)?

    init(beforeReturn: (@Sendable () -> Void)? = nil) {
        self.beforeReturn = beforeReturn
    }

    func downloadAndVerify(
        _: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome {
        onProgress(.downloading, 100)
        onProgress(.extracting, 100)
        beforeReturn?()
        return .verified(archiveSHA256: Data(repeating: 0x22, count: 32))
    }
}

@MainActor
@Suite("Host Remote Update Session Open Through Sparkle Preparation", .serialized)
struct HostRemoteUpdatePreparationTests {
    @Test(
        "Sparkle network and admin-auth errors during preparation keep Session open and reach Client",
        .timeLimit(.minutes(1))
    )
    func sparklePreparationFailuresKeepSessionOpenAndDeliverTypedErrorsToClient() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let sparkleController = makeSparkleController(updater: fakeUpdater)
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkleController, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 1
        )
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)
        #expect(host.remoteUpdate.isRelaunchCommitted == true)

        fakeUpdater.sessionInProgress = false
        let networkError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue))
        sparkleController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: networkError)
        let netStatus = try await receiveUpdateStatus(on: client) { $0.state == .failed(.networkError) }
        #expect(netStatus.state == .failed(.networkError))
        #expect(host.remoteUpdate.isRelaunchCommitted == false)
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)

        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 2
        )
        #expect(host.remoteUpdate.isRelaunchCommitted == true)
        fakeUpdater.sessionInProgress = false
        let authLater = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationAuthorizeLaterError.rawValue)
        )
        sparkleController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: authLater)
        let authStatus = try await receiveUpdateStatus(on: client) { $0.state == .failed(.requiresAdminAuth) }
        #expect(authStatus.state == .failed(.requiresAdminAuth))
        #expect(host.remoteUpdate.isRelaunchCommitted == false)
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)
    }

    @Test(
        "Session closes with hostUpdating only when Sparkle is ready to restart",
        .timeLimit(.minutes(1))
    )
    func sessionClosesWithHostUpdatingAtRestartNotBeforeDownload() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let sparkleController = makeSparkleController(updater: fakeUpdater)
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkleController, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 1
        )
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)

        sparkleController.handleWillDownloadUpdate()
        #expect(sparkleController.handleDownloadedUpdate(isDeltaUpdate: false) == true)

        let immediateInvoked = Mutex(false)
        let autoDownloadAtInvoke = Mutex<Bool?>(nil)
        let stalled = sparkleController.handleSilentInstallReadyForQuit(candidate: target) {
            MainActor.assumeIsolated {
                autoDownloadAtInvoke.withLock { $0 = fakeUpdater.automaticallyDownloadsUpdates }
            }
            immediateInvoked.withLock { $0 = true }
        }
        #expect(stalled == true)

        let (states, revoke) = await collectUntilRevoke(on: client)
        try await waitUntilMain { immediateInvoked.withLock { $0 } }
        #expect(states.contains(.relaunching(target)))
        #expect(revoke == .hostUpdating)
        #expect(autoDownloadAtInvoke.withLock { $0 } == false)
        #expect(host.isHosting == false)
    }

    @Test(
        "Staged signature failure at quit cancels installer, clears commit, and notifies open Client",
        .timeLimit(.minutes(1))
    )
    func stagedSignatureFailureAtQuitCancelsInstallerClearsCommitAndNotifiesClient() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let sparkleController = makeSparkleController(updater: fakeUpdater, signatureResult: .rejectedDeveloperID)
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkleController, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 1
        )
        #expect(host.remoteUpdate.isRelaunchCommitted == true)
        sparkleController.handleWillDownloadUpdate()
        #expect(sparkleController.handleDownloadedUpdate(isDeltaUpdate: false) == true)

        let stalled = sparkleController.handleSilentInstallReadyForQuit(candidate: target) {}
        #expect(stalled == false)
        #expect(sparkleController.allowSparkleRelaunch == false)
        #expect(fakeUpdater.automaticallyDownloadsUpdates == false)

        fakeUpdater.sessionInProgress = false
        sparkleController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
        #expect(fakeUpdater.checkForUpdatesCalls == 1)
        sparkleController.userDriver?.handleRemoteUpdateFound(stage: .installing) { _ in }
        sparkleController.handleUpdateCycleFinished(updateCheck: .updates, error: nil)

        let denied = try await receiveUpdateStatus(on: client) { $0.state == .failed(.signatureInvalid) }
        #expect(denied.state == .failed(.signatureInvalid))
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)
        #expect(host.remoteUpdate.isRelaunchCommitted == false)
    }

    @Test(
        "Accessibility loss right before staging authorization audits, sends viewOnlyDenied, and clears state",
        .timeLimit(.minutes(1))
    )
    func accessibilityLossBeforeStagingAuthorizationAuditsSendsViewOnlyDeniedAndClearsState() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let sparkleController = makeSparkleController(
            updater: fakeUpdater,
            beforePreflightReturns: { accessChecker.setTrusted(false) }
        )
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(
            driver: sparkleController,
            auditLog: auditLog,
            accessibilityChecker: accessChecker
        )
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await probeAndRequestInstall(
            client: client,
            sparkleController: sparkleController,
            target: target
        )

        try await waitUntilMain { sparkleController.remotePhase == .idle }
        #expect(fakeUpdater.checkForUpdatesInBackgroundCalls == 0)
        #expect(host.remoteUpdate.stagedCandidate == nil)
        #expect(host.remoteUpdate.hasInstallRequest == false)
        try #require(auditLog.snapshot().contains { $0.result == "view_only_denied" })
        let denied = try await receiveUpdateStatus(on: client) { $0.state == .failed(.viewOnlyDenied) }
        #expect(denied.state == .failed(.viewOnlyDenied))
    }

    @Test(
        "Sparkle never stages an install-on-quit before commit and ordinary quit after denied commit installs nothing",
        .timeLimit(.minutes(1))
    )
    func ordinaryHostQuitAfterDeniedCommitNeverStagesInstallOnQuit() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let sparkleController = makeSparkleController(updater: fakeUpdater)
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkleController, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 1
        )
        #expect(host.remoteUpdate.isRelaunchCommitted == true)
        #expect(host.isHosting == true)
        #expect(host.activeSessionID != nil)

        fakeUpdater.sessionInProgress = false
        let netError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue))
        sparkleController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: netError)
        _ = try await receiveUpdateStatus(on: client) { $0.state == .failed(.networkError) }
        #expect(host.remoteUpdate.isRelaunchCommitted == false)

        let deniedUpdater = PrepFakeSparkleUpdater()
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let deniedSparkle = makeSparkleController(
            updater: deniedUpdater,
            beforePreflightReturns: { accessChecker.setTrusted(false) }
        )
        let (deniedHost, deniedClient) = try await makeConnectedHost(
            driver: deniedSparkle,
            auditLog: InMemoryCareAuditLog(),
            accessibilityChecker: accessChecker
        )
        defer { Task { await deniedClient.close() } }

        try await probeAndRequestInstall(
            client: deniedClient,
            sparkleController: deniedSparkle,
            target: target
        )
        try await waitUntilMain { deniedSparkle.remotePhase == .idle }
        await deniedHost.shutdownForTermination()
        #expect(deniedUpdater.checkForUpdatesInBackgroundCalls == 0)
        #expect(deniedSparkle.allowSparkleRelaunch == false)
        #expect(deniedHost.remoteUpdate.isRelaunchCommitted == false)
        #expect(deniedHost.isHosting == false)
    }

    @Test(
        "Sparkle preparation reports readyToInstall during download and defers installing until extraction",
        .timeLimit(.minutes(1))
    )
    func sparklePreparationDefersInstallingStatusUntilSparkleExtraction() async throws {
        let fakeUpdater = PrepFakeSparkleUpdater()
        let sparkleController = makeSparkleController(updater: fakeUpdater)
        var emittedEvents: [HostRemoteUpdateEvent] = []
        let auditLog = InMemoryCareAuditLog()
        let (host, client) = try await makeConnectedHost(driver: sparkleController, auditLog: auditLog)
        defer { Task { await client.close()
            await host.stopHosting()
        } }
        let originalOnRemoteEvent = sparkleController.onRemoteEvent
        sparkleController.onRemoteEvent = { event in
            emittedEvents.append(event)
            originalOnRemoteEvent?(event)
        }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        try await startInstallThroughPreflight(
            client: client,
            sparkleController: sparkleController,
            fakeUpdater: fakeUpdater,
            target: target,
            expectedBgCalls: 1
        )
        #expect(emittedEvents.contains(.readyToInstall(target)))
        #expect(!emittedEvents.contains(.installing(target)))

        sparkleController.handleWillDownloadUpdate()
        #expect(sparkleController.handleDownloadedUpdate(isDeltaUpdate: false) == true)
        #expect(!emittedEvents.contains(.installing(target)))

        sparkleController.handleWillExtractUpdate()
        #expect(emittedEvents.contains(.installing(target)))
        let installingStatus = try await receiveUpdateStatus(on: client) { $0.state == .installing(target) }
        #expect(installingStatus.state == .installing(target))
    }
}

private extension HostRemoteUpdatePreparationTests {
    func makeSparkleController(
        updater: PrepFakeSparkleUpdater,
        signatureResult: HostUpdateSignatureVerificationResult = .verified,
        beforePreflightReturns: (@Sendable () -> Void)? = nil
    ) -> SparkleHostUpdateController {
        let availability = HostUpdateAvailability.ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        )
        return SparkleHostUpdateController(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999"),
            availability: availability,
            defaultIncludesBeta: false,
            entitlementMode: .storeKitManaged,
            userDefaults: nil,
            authChecker: PrepAuthChecker(),
            signatureVerifier: PrepSignatureVerifier(result: signatureResult),
            preflightVerifier: PrepPreflightVerifier(beforeReturn: beforePreflightReturns),
            updaterOverride: updater
        )
    }

    func makeConnectedHost(
        driver: SparkleHostUpdateController,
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

    func probeAndRequestInstall(
        client: ClientQuicTransport,
        sparkleController: SparkleHostUpdateController,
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
        sparkleController.handleProbedUpdateFound(candidate: candidate)
        sparkleController.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
    }

    func startInstallThroughPreflight(
        client: ClientQuicTransport,
        sparkleController: SparkleHostUpdateController,
        fakeUpdater: PrepFakeSparkleUpdater,
        target: HostUpdateVersionInfo,
        expectedBgCalls: Int
    ) async throws {
        try await probeAndRequestInstall(client: client, sparkleController: sparkleController, target: target)
        try await waitUntilMain { fakeUpdater.checkForUpdatesInBackgroundCalls == expectedBgCalls }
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

    func collectUntilRevoke(on client: ClientQuicTransport) async -> ([HostUpdateState], RevokeSessionReason?) {
        var states: [HostUpdateState] = []
        var revoke: RevokeSessionReason?
        for _ in 0 ..< 12 {
            do {
                let frame = try await client.receiveFrame()
                guard frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) else {
                    continue
                }
                switch message {
                case let .hostUpdateStatus(payload):
                    states.append(payload.state)
                case let .revokeSession(reason):
                    revoke = reason
                default:
                    break
                }
                if revoke != nil { break }
            } catch {
                break
            }
        }
        return (states, revoke)
    }
}
