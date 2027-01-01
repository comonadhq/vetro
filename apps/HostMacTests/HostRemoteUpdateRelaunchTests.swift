import AppKit
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

private struct RelaunchIdentityFixture {
    let hostKey = NoisePrivateKey()
    let clientKey = NoisePrivateKey()
    let peerStore: InMemoryPeerStore

    init() {
        peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
    }
}

@MainActor
private final class MinimalFakeSparkleUpdater: SparkleUpdaterSessionDriving {
    var canCheckForUpdates = true
    var sessionInProgress = false
    var allowsAutomaticUpdates = true
    var automaticallyDownloadsUpdates = false
    private(set) var checkForUpdatesInBackgroundCalls = 0
    func checkForUpdates() {}
    func checkForUpdateInformation() {}
    func checkForUpdatesInBackground() { checkForUpdatesInBackgroundCalls += 1 }
}

private struct AlwaysAllowAuthChecker: HostUpdateInstallAuthorizationChecking {
    func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool { false }
}

private struct AlwaysValidSignatureVerifier: HostUpdateSignatureVerifying {
    func verifyStagedUpdate(_: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        .verified
    }
}

private struct ImmediateVerifiedPreflight: HostUpdateArchivePreflightVerifying {
    func downloadAndVerify(
        _: HostUpdatePreflightRequest,
        onProgress _: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome {
        .verified(archiveSHA256: Data(repeating: 0x11, count: 32))
    }
}

@MainActor
@Suite("Host Remote Update Relaunch Hosting Restoration", .serialized)
struct HostRemoteUpdateRelaunchTests {
    @Test(
        "Update relaunch restores active hosting so a paired Client reconnects across two Host processes",
        .timeLimit(.minutes(1))
    )
    func pairedClientReconnectsAcrossTwoHostProcessesAfterUpdateRelaunch() async throws {
        let suiteName = "uk.co.comonad.vetro.host.test-relaunch-\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaultsSuite(suiteName, defaults: sharedDefaults) }

        let ids = RelaunchIdentityFixture()
        let oldDriver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999")
        )
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let oldHost = try makeHost(ids: ids, driver: oldDriver, relaunchDefaults: sharedDefaults, clock: { 5000 })
        try await oldHost.startHosting(port: 0)
        let savedPort = try #require(oldHost.listeningPort)
        try await triggerCommittedRelaunch(on: oldHost, port: savedPort, ids: ids, driver: oldDriver, target: target)

        let newDriver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.1", buildNumber: "10001000")
        )
        let newHost = try makeHost(ids: ids, driver: newDriver, relaunchDefaults: sharedDefaults, clock: { 5025 })
        defer { Task { await newHost.stopHosting() } }
        #expect(newHost.isHosting == false)

        let delegate = HostApplicationDelegate()
        delegate.environment = [:]
        delegate.signInFolderParent = FileManager.default.temporaryDirectory.appending(path: "vetro-none")
        delegate.controller = newHost
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        try await waitUntilMain { newHost.isHosting }
        #expect(newHost.listeningPort == savedPort)
        try await verifyPairedReconnect(
            to: newHost,
            port: savedPort,
            ids: ids,
            driver: newDriver,
            expectedVersion: target
        )

        let thirdHost = try makeHost(ids: ids, driver: newDriver, relaunchDefaults: sharedDefaults, clock: { 5030 })
        #expect(await thirdHost.resumeHostingAfterUpdateRelaunchIfNeeded() == false)
        #expect(thirdHost.isHosting == false)
    }

    @Test("Relaunch resume ignores expired markers and falls back when preferred port is occupied")
    func relaunchResumeEnforcesTTLAndPortFallback() async throws {
        let suiteName = "uk.co.comonad.vetro.host.test-relaunch-ttl-\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaultsSuite(suiteName, defaults: sharedDefaults) }

        let store = HostUpdateRelaunchResumeStore(defaults: sharedDefaults)
        store.record(PendingHostUpdateRelaunchResume(
            recordedAtUnixSeconds: 1000,
            preferredPort: 0,
            restoreTokenCloudflareNamedTunnel: false,
            cloudflareLoopbackPort: nil,
            targetVersion: "1.0.1",
            targetBuild: "10001000"
        ))
        let expiredHost = try makeHost(
            ids: RelaunchIdentityFixture(),
            driver: ScriptedRemoteUpdateDriver(),
            relaunchDefaults: sharedDefaults,
            clock: { 1601 }
        )
        #expect(await expiredHost.resumeHostingAfterUpdateRelaunchIfNeeded() == false)
        #expect(expiredHost.isHosting == false)

        let occupier = try makeHost(
            ids: RelaunchIdentityFixture(),
            driver: ScriptedRemoteUpdateDriver(),
            relaunchDefaults: nil,
            clock: { 2000 }
        )
        try await occupier.startHosting(port: 0)
        defer { Task { await occupier.stopHosting() } }
        let busyPort = try #require(occupier.listeningPort)

        store.record(PendingHostUpdateRelaunchResume(
            recordedAtUnixSeconds: 2000,
            preferredPort: busyPort,
            restoreTokenCloudflareNamedTunnel: false,
            cloudflareLoopbackPort: nil,
            targetVersion: "1.0.1",
            targetBuild: "10001000"
        ))
        let fallbackHost = try makeHost(
            ids: RelaunchIdentityFixture(),
            driver: ScriptedRemoteUpdateDriver(),
            relaunchDefaults: sharedDefaults,
            clock: { 2010 }
        )
        defer { Task { await fallbackHost.stopHosting() } }
        #expect(await fallbackHost.resumeHostingAfterUpdateRelaunchIfNeeded() == true)
        #expect(fallbackHost.isHosting == true)
        #expect(fallbackHost.listeningPort != nil)
        #expect(fallbackHost.listeningPort != busyPort)
    }

    @Test("Relaunch resume restores saved token-based Cloudflare Named Tunnel without storing secrets in defaults")
    func relaunchResumeRestoresSavedTokenCloudflareNamedTunnel() async throws {
        let suiteName = "uk.co.comonad.vetro.host.test-relaunch-cf-\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaultsSuite(suiteName, defaults: sharedDefaults) }

        let configStore = HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
        let secretToken = sampleTunnelToken("relaunch")
        let ids = RelaunchIdentityFixture()
        let oldDriver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999")
        )
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")

        let oldHost = try makeHost(
            ids: ids,
            driver: oldDriver,
            relaunchDefaults: sharedDefaults,
            cloudflareConfigStore: configStore,
            clock: { 8000 }
        )
        try await oldHost.startHosting(port: 0)
        _ = try await oldHost.startCloudflareNamedTunnel(
            hostname: "studio.example.com",
            tunnelToken: secretToken,
            loopbackPort: 0
        )
        #expect(oldHost.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: "studio.example.com"))

        let savedPort = try #require(oldHost.listeningPort)
        try await triggerCommittedRelaunch(on: oldHost, port: savedPort, ids: ids, driver: oldDriver, target: target)

        let storedRaw = try #require(sharedDefaults.data(forKey: HostUpdateRelaunchResumeStore.storageKey))
        let storedText = try #require(String(bytes: storedRaw, encoding: .utf8))
        #expect(!storedText.contains(secretToken))

        let newHost = try makeHost(
            ids: ids,
            driver: ScriptedRemoteUpdateDriver(
                currentVersion: HostReleaseVersion(marketingVersion: "1.0.1", buildNumber: "10001000")
            ),
            relaunchDefaults: sharedDefaults,
            cloudflareConfigStore: configStore,
            clock: { 8015 }
        )
        defer { Task { await newHost.stopHosting() } }
        #expect(await newHost.resumeHostingAfterUpdateRelaunchIfNeeded() == true)
        #expect(newHost.isHosting == true)
        #expect(newHost.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: "studio.example.com"))
    }

    @Test("Failed Sparkle relaunch handoff clears committed state, accepts new Sessions, and restores hosting")
    func failedRelaunchHandoffRestoresHostingAndAcceptsReconnects() async throws {
        let suiteName = "uk.co.comonad.vetro.host.test-relaunch-fail-\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaultsSuite(suiteName, defaults: sharedDefaults) }

        let ids = RelaunchIdentityFixture()
        let auditLog = InMemoryCareAuditLog()
        let currentVersion = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let driver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999")
        )
        let host = try makeHost(
            ids: ids,
            driver: driver,
            relaunchDefaults: sharedDefaults,
            auditLog: auditLog,
            clock: { 9000 }
        )
        defer { Task { await host.stopHosting() } }
        try await host.startHosting(port: 0)
        let savedPort = try #require(host.listeningPort)

        try await triggerCommittedRelaunch(on: host, port: savedPort, ids: ids, driver: driver, target: target)
        #expect(host.isHosting == false)
        #expect(host.remoteUpdate.isRelaunchCommitted == true)

        await driver.onRelaunchHandoffFailed?(.installFailed)

        #expect(host.remoteUpdate.isRelaunchCommitted == false)
        #expect(host.remoteUpdate.authorityGate.isRelaunchCommitted == false)
        #expect(host.isHosting == true)
        #expect(host.listeningPort == savedPort)
        #expect(auditLog.snapshot().contains { $0.action == "host_update_relaunch" && $0.result == "install_failed" })

        try await verifyPairedReconnect(
            to: host,
            port: savedPort,
            ids: ids,
            driver: driver,
            expectedVersion: currentVersion,
            expectedCheckCalls: 2
        )
    }

    @Test("A failed update does not start sharing after a stop by the owner [control:host-share-failed-update]")
    func failedUpdateKeepsTheStopOfTheOwner() async throws {
        let suiteName = "uk.co.comonad.vetro.host.test-relaunch-stop-\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { cleanupDefaultsSuite(suiteName, defaults: sharedDefaults) }
        let ids = RelaunchIdentityFixture()
        let driver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999")
        )
        let host = try makeHost(ids: ids, driver: driver, relaunchDefaults: sharedDefaults, clock: { 9000 })
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try await triggerCommittedRelaunch(on: host, port: port, ids: ids, driver: driver, target: target)

        await host.turnSharingOff()
        await driver.onRelaunchHandoffFailed?(.installFailed)

        #expect(!host.isHosting)
    }

    @Test("Cancel arriving after atomic gate commits is refused with busy and never cancels driver")
    func cancelAfterAtomicGateCommitRefusesCancelAndPreservesFlow() async throws {
        let ids = RelaunchIdentityFixture()
        let auditLog = InMemoryCareAuditLog()
        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let driver = ScriptedRemoteUpdateDriver(
            currentVersion: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999")
        )
        let host = try makeHost(ids: ids, driver: driver, relaunchDefaults: nil, auditLog: auditLog, clock: { 9100 })
        defer { Task { await host.stopHosting() } }
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)

        let client = ClientQuicTransport(clientStaticKey: ids.clientKey)
        defer { Task { await client.close() } }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: ids.hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }

        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        try await waitUntilMain { driver.startCheckCalls == 1 }
        try driver.emitAvailable(HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Atomic gate test."))
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
        try await waitUntilMain { driver.installedTargets == [target] }

        let sessionID = try #require(host.activeSessionID)
        let attemptID = try #require(host.remoteUpdate.attemptID)
        let committed = host.remoteUpdate.authorityGate.commitRelaunchIfArmed(
            sessionID: sessionID,
            attemptID: attemptID,
            isAccessible: { true }
        )
        #expect(committed == true)

        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.cancelHostUpdate.encode()))
        let reply = try await receiveUpdateStatus(on: client) {
            if case .failed = $0.state { true } else { false }
        }
        #expect(reply.state == .failed(.busy))
        #expect(driver.cancelCalls == 0)
        #expect(host.remoteUpdate.stagedCandidate == target)
        #expect(host.remoteUpdate.isRelaunchCommitted == true)
    }

    @Test("Committed handoff that cannot launch Sparkle still triggers recovery")
    func committedHandoffThatCannotLaunchSparkleTriggersRecovery() async throws {
        let fakeUpdater = MinimalFakeSparkleUpdater()
        let availability = HostUpdateAvailability.ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        )
        let controller = SparkleHostUpdateController(
            availability: availability,
            defaultIncludesBeta: false,
            entitlementMode: .storeKitManaged,
            userDefaults: nil,
            authChecker: AlwaysAllowAuthChecker(),
            signatureVerifier: AlwaysValidSignatureVerifier(),
            preflightVerifier: ImmediateVerifiedPreflight(),
            updaterOverride: fakeUpdater
        )
        var recoveredReason: HostUpdateFailureReason?
        controller.onBeforeRelaunch = { [weak controller] _, _ in
            _ = controller?.cancelRemoteUpdate()
            return true
        }
        controller.onCommittedPreparationFailed = { reason in
            recoveredReason = reason
        }
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let candidate = SparkleUpdateCandidate(
            displayVersion: "1.0.2",
            buildVersion: "10001002",
            releaseNotesHTML: nil,
            installationType: "application",
            isInformationOnly: false,
            edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString(),
            fileURL: URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip")
        )
        #expect(controller.startRemoteCheck() == nil)
        controller.handleProbedUpdateFound(candidate: candidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { recoveredReason != nil }
        #expect(recoveredReason == .installFailed)
        #expect(fakeUpdater.checkForUpdatesInBackgroundCalls == 0)
        #expect(controller.remotePhase == .idle)
    }
}

private extension HostRemoteUpdateRelaunchTests {
    func triggerCommittedRelaunch(
        on host: HostSessionController,
        port: UInt16,
        ids: RelaunchIdentityFixture,
        driver: ScriptedRemoteUpdateDriver,
        target: HostUpdateVersionInfo
    ) async throws {
        let available = try HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Signed relaunch fix.")
        let client = ClientQuicTransport(clientStaticKey: ids.clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: ids.hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }

        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        try await waitUntilMain { driver.startCheckCalls == 1 }
        driver.emitAvailable(available)
        _ = try await receiveUpdateStatus(on: client) {
            if case .available = $0.state { true } else { false }
        }
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
                .encode()
        ))
        try await waitUntilMain { driver.installedTargets == [target] }
        await driver.completeExtractionAndRequestRelaunch(for: target)
        #expect(driver.didInvokeFinalRelaunch == true)
        await client.close()
        try await waitUntilMain { !host.isHosting }
    }

    func verifyPairedReconnect(
        to host: HostSessionController,
        port: UInt16,
        ids: RelaunchIdentityFixture,
        driver: ScriptedRemoteUpdateDriver,
        expectedVersion: HostUpdateVersionInfo,
        expectedCheckCalls: Int = 1
    ) async throws {
        let client = ClientQuicTransport(clientStaticKey: ids.clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: ids.hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { host.activeSessionWelcomeSent }
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.checkHostUpdate.encode()))
        try await waitUntilMain { driver.startCheckCalls == expectedCheckCalls }
        driver.emitEvent(.upToDate)
        let confirmed = try await receiveUpdateStatus(on: client) { $0.state == .upToDate }
        #expect(confirmed.current == expectedVersion)
        await client.close()
    }

    func makeHost(
        ids: RelaunchIdentityFixture,
        driver: ScriptedRemoteUpdateDriver,
        relaunchDefaults: UserDefaults?,
        cloudflareConfigStore: HostCloudflareConfigStore? = nil,
        auditLog: any CareAuditLogging = InMemoryCareAuditLog(),
        clock: @escaping HostQuicServer.Clock
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: ids.hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: ids.peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflareConfigStore: cloudflareConfigStore,
            clock: clock,
            careServices: HostCareServices(auditLog: auditLog),
            remoteUpdateDriver: driver,
            remoteUpdateRelaunchDefaults: relaunchDefaults
        )
    }

    func receiveUpdateStatus(
        on client: ClientQuicTransport,
        matching predicate: (HostUpdateStatusPayload) -> Bool
    ) async throws -> HostUpdateStatusPayload {
        for _ in 0 ..< 10 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .hostUpdateStatus(payload) = try ControlMessage.decode(frame.payload),
               predicate(payload) {
                return payload
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }

    func cleanupDefaultsSuite(_ suiteName: String, defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: suiteName)
        let preferencesURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suiteName).plist")
        try? FileManager.default.removeItem(at: preferencesURL)
    }
}
