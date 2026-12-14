import CoreProtocol
import Foundation
import Sparkle
import Synchronization
import Testing
@testable import VetroHost

@MainActor
private final class FakeSparkleUpdater: SparkleUpdaterSessionDriving {
    var canCheckForUpdates = true
    var sessionInProgress = false
    var allowsAutomaticUpdates = true
    var automaticallyDownloadsUpdates = false
    var onCheckForUpdates: (() -> Void)?
    private(set) var checkForUpdatesCalls = 0
    private(set) var checkForUpdateInformationCalls = 0
    private(set) var checkForUpdatesInBackgroundCalls = 0

    func checkForUpdates() {
        checkForUpdatesCalls += 1
        onCheckForUpdates?()
    }

    func checkForUpdateInformation() { checkForUpdateInformationCalls += 1 }
    func checkForUpdatesInBackground() { checkForUpdatesInBackgroundCalls += 1 }
}

private struct StubSparkleAuthChecker: HostUpdateInstallAuthorizationChecking {
    let needsAdmin: Bool
    func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool { needsAdmin }
}

private struct StubSparkleSignatureVerifier: HostUpdateSignatureVerifying {
    let result: HostUpdateSignatureVerificationResult
    let persistentDownloadValid: Bool

    init(result: HostUpdateSignatureVerificationResult, persistentDownloadValid: Bool = true) {
        self.result = result
        self.persistentDownloadValid = persistentDownloadValid
    }

    func verifyStagedUpdate(_: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        result
    }

    func verifyAndPurgeUnverifiedPersistentDownloads(_: HostUpdateDownloadedArchiveCheckInput) -> Bool {
        persistentDownloadValid
    }
}

private struct StubPreflightVerifier: HostUpdateArchivePreflightVerifying {
    let outcome: HostUpdatePreflightOutcome
    let holdGate: (@Sendable () async -> Void)?

    init(
        outcome: HostUpdatePreflightOutcome = .verified(archiveSHA256: Data(repeating: 0x11, count: 32)),
        holdGate: (@Sendable () async -> Void)? = nil
    ) {
        self.outcome = outcome
        self.holdGate = holdGate
    }

    func downloadAndVerify(
        _: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome {
        onProgress(.downloading, 50)
        if let holdGate {
            await holdGate()
        }
        onProgress(.extracting, 100)
        return outcome
    }
}

@MainActor
@Suite("Host Remote Update Sparkle Driver, Signature, and Error Classification", .serialized)
struct HostRemoteUpdateSparkleTests {
    @Test("Sparkle error classifier inspects wrapped validation and permission errors")
    func sparkleErrorClassifierUnwrapsNestedValidationAndPermissions() {
        let sigError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.signatureError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: sigError) == .signatureInvalid)

        let innerValidation = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.validationError.rawValue))
        let installerBridge = NSError(
            domain: SUSparkleErrorDomain,
            code: 4005,
            userInfo: [NSUnderlyingErrorKey: innerValidation]
        )
        let wrappedValidation = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationError.rawValue),
            userInfo: [NSUnderlyingErrorKey: installerBridge]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedValidation) == .signatureInvalid)

        let wrappedUnarchiveSig = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.unarchivingError.rawValue),
            userInfo: [NSUnderlyingErrorKey: innerValidation]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedUnarchiveSig) == .signatureInvalid)

        let cocoaWriteDenied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let wrappedWriteDenied = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationError.rawValue),
            userInfo: [NSUnderlyingErrorKey: cocoaWriteDenied]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedWriteDenied) == .requiresAdminAuth)

        let authLater = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationAuthorizeLaterError.rawValue)
        )
        #expect(SparkleErrorClassifier.failureReason(for: authLater) == .requiresAdminAuth)

        let writeNoPerm = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationWriteNoPermissionError.rawValue)
        )
        #expect(SparkleErrorClassifier.failureReason(for: writeNoPerm) == .requiresAdminAuth)

        let cancelErr = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationCanceledError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: cancelErr) == .cancelled)

        let downloadErr = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: downloadErr) == .networkError)

        let urlErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(SparkleErrorClassifier.failureReason(for: urlErr) == .networkError)
    }

    @Test("Release notes sanitizer and admin-auth bundle checker obey contracts")
    func releaseNotesSanitizerAndAdminAuthCheckerObeyContracts() {
        let sanitized = HostRemoteUpdateReleaseNotes.sanitize(
            "<h2>Release 1.0.1</h2><p>Fixes &amp; improvements &lt;safe&gt;.</p>"
        )
        #expect(sanitized == "Release 1.0.1 Fixes & improvements <safe>.")

        let longNotes = String(repeating: "é", count: 3000)
        let truncated = HostRemoteUpdateReleaseNotes.sanitize(longNotes)
        #expect(truncated.utf8.count <= HostUpdateWireLimits.maxReleaseNotesBytes)

        let checker = SystemHostUpdateAuthChecker()
        #expect(checker.requiresAdminAuthorization(bundlePath: "/tmp", installationType: "package") == true)
        #expect(checker.requiresAdminAuthorization(
            bundlePath: "/System/Library/CoreServices/Finder.app",
            installationType: "application"
        ) == true)

        let tmpBundleURL = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("vetro-s3-group-\(UUID().uuidString).app", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpBundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpBundleURL) }
        var bundleStat = stat()
        if lstat(tmpBundleURL.path, &bundleStat) == 0, bundleStat.st_gid == 0, geteuid() != 0 {
            #expect(checker.requiresAdminAuthorization(
                bundlePath: tmpBundleURL.path,
                installationType: "application"
            ) == true)
        }
    }

    @Test("SparkleHostUpdateController drives preflight, silent background install, and restores auto-download")
    func sparkleControllerUsesSilentProbeAndBackgroundInstall() async throws {
        let (suiteName, defaults) = try makeTempDefaults(tag: "silent")
        defer { cleanupDefaults(suiteName, defaults: defaults) }

        let fakeUpdater = FakeSparkleUpdater()
        let controller = makeController(defaults: defaults, updater: fakeUpdater)
        var events: [HostRemoteUpdateEvent] = []
        controller.onRemoteEvent = { events.append($0) }
        controller.onBeforeRelaunch = { _, _ in true }

        #expect(controller.startRemoteCheck() == nil)
        #expect(fakeUpdater.checkForUpdateInformationCalls == 1)
        #expect(fakeUpdater.checkForUpdatesCalls == 0)

        let missingSigController = makeController(defaults: defaults, updater: FakeSparkleUpdater())
        var missingSigEvents: [HostRemoteUpdateEvent] = []
        missingSigController.onRemoteEvent = { missingSigEvents.append($0) }
        #expect(missingSigController.startRemoteCheck() == nil)
        missingSigController.handleProbedUpdateFound(candidate: makeCandidate(edSignatureBase64: nil))
        #expect(missingSigEvents.contains(.failed(.signatureInvalid)))

        let signedCandidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        controller.handleProbedUpdateFound(candidate: signedCandidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let wrongTarget = try HostUpdateVersionInfo(version: "1.0.9", build: "10001009")
        #expect(controller.startRemoteInstall(expected: wrongTarget) == .versionMismatch)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { fakeUpdater.checkForUpdatesInBackgroundCalls == 1 }
        #expect(fakeUpdater.checkForUpdatesCalls == 0)
        #expect(fakeUpdater.automaticallyDownloadsUpdates == true)

        controller.handleWillDownloadUpdate()
        #expect(controller.handleDownloadedUpdate(isDeltaUpdate: false) == true)
        #expect(!events.contains(.installing(target)))
        controller.handleWillExtractUpdate()
        #expect(events.contains(.installing(target)))

        let invokedImmediateInstall = Mutex(false)
        let autoDownloadAtInstallInvoke = Mutex<Bool?>(nil)
        let stalled = controller.handleSilentInstallReadyForQuit(candidate: target) {
            MainActor.assumeIsolated {
                autoDownloadAtInstallInvoke.withLock { $0 = fakeUpdater.automaticallyDownloadsUpdates }
            }
            invokedImmediateInstall.withLock { $0 = true }
        }
        #expect(stalled == true)
        try await waitUntilMain { invokedImmediateInstall.withLock { $0 } }
        #expect(autoDownloadAtInstallInvoke.withLock { $0 } == false)
        #expect(fakeUpdater.automaticallyDownloadsUpdates == false)
        #expect(controller.didStartRelaunchHandoff == true)
        #expect(events.contains(.checking))
        #expect(events.contains(.readyToInstall(target)))
        #expect(events.contains(.installing(target)))
    }

    @Test("SparkleHostUpdateController maps preflight and deferred authorization denials to requiresAdminAuth")
    func sparkleControllerMapsPreflightAndDeferredAuthorizationDenials() async throws {
        let (suiteName, defaults) = try makeTempDefaults(tag: "auth")
        defer { cleanupDefaults(suiteName, defaults: defaults) }

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let signedCandidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())

        let authFallbackUpdater = FakeSparkleUpdater()
        let authFallbackController = makeController(defaults: defaults, updater: authFallbackUpdater)
        var authEvents: [HostRemoteUpdateEvent] = []
        authFallbackController.onRemoteEvent = { authEvents.append($0) }
        #expect(authFallbackController.startRemoteCheck() == nil)
        authFallbackController.handleProbedUpdateFound(candidate: signedCandidate)
        authFallbackController.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(authFallbackController.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { authFallbackUpdater.checkForUpdatesInBackgroundCalls == 1 }

        var downloadedChoice: SPUUserUpdateChoice?
        authFallbackController.userDriver?.handleRemoteUpdateFound(stage: .downloaded) { downloadedChoice = $0 }
        #expect(downloadedChoice == .skip)
        defaults.set("10001002", forKey: "SUSkippedVersion")
        authFallbackController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
        #expect(defaults.object(forKey: "SUSkippedVersion") == nil)
        #expect(authFallbackUpdater.automaticallyDownloadsUpdates == false)
        #expect(authFallbackController.userDriver?.mode == .local)
        #expect(authEvents.contains(.failed(.requiresAdminAuth)))

        let adminPreflightController = makeController(
            defaults: defaults,
            needsAdmin: true,
            updater: FakeSparkleUpdater()
        )
        #expect(adminPreflightController.startRemoteCheck() == nil)
        adminPreflightController.handleProbedUpdateFound(candidate: signedCandidate)
        adminPreflightController.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(adminPreflightController.startRemoteInstall(expected: target) == .requiresAdminAuth)
        #expect(adminPreflightController.userDriver?.mode == .local)
    }
}

extension HostRemoteUpdateSparkleTests {
    @Test("Sparkle background install never starts until dual signature and live authorization pass")
    func sparkleBackgroundInstallNeverStartsBeforeDualSignatureAndLiveAuth() async throws {
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let signedCandidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())

        let deniedAuthUpdater = FakeSparkleUpdater()
        let deniedAuthController = makeController(defaults: nil, updater: deniedAuthUpdater)
        deniedAuthController.onBeforeRelaunch = { _, _ in false }
        #expect(deniedAuthController.startRemoteCheck() == nil)
        deniedAuthController.handleProbedUpdateFound(candidate: signedCandidate)
        deniedAuthController.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(deniedAuthController.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { deniedAuthController.remotePhase == .idle }
        #expect(deniedAuthUpdater.checkForUpdatesInBackgroundCalls == 0)

        let badSigUpdater = FakeSparkleUpdater()
        let badSigController = makeController(
            defaults: nil,
            preflightOutcome: .signatureInvalid,
            updater: badSigUpdater
        )
        var badSigEvents: [HostRemoteUpdateEvent] = []
        badSigController.onRemoteEvent = { badSigEvents.append($0) }
        let commitCalled = Mutex(false)
        badSigController.onBeforeRelaunch = { _, _ in
            commitCalled.withLock { $0 = true }
            return true
        }
        #expect(badSigController.startRemoteCheck() == nil)
        badSigController.handleProbedUpdateFound(candidate: signedCandidate)
        badSigController.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(badSigController.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { badSigEvents.contains(.failed(.signatureInvalid)) }
        #expect(commitCalled.withLock { $0 } == false)
        #expect(badSigUpdater.checkForUpdatesInBackgroundCalls == 0)
    }

    @Test("Defense-in-depth staged signature failure cancels headlessly, preserves skip prefs, and triggers recovery")
    func sparkleControllerAbortsWhenEitherSignatureCheckFails() async throws {
        let (suiteName, defaults) = try makeTempDefaults(tag: "sig-skip-prefs")
        defer { cleanupDefaults(suiteName, defaults: defaults) }
        defaults.set("10000800", forKey: "SUSkippedVersion")
        defaults.set("3.0.0", forKey: "SUSkippedMajorVersion")
        defaults.set("30000001", forKey: "SUSkippedMajorSubreleaseVersion")

        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let signedCandidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        for failure in [HostUpdateSignatureVerificationResult.rejectedEd25519, .rejectedDeveloperID] {
            let fakeUpdater = FakeSparkleUpdater()
            fakeUpdater.onCheckForUpdates = {
                defaults.removeObject(forKey: "SUSkippedVersion")
                defaults.removeObject(forKey: "SUSkippedMajorVersion")
                defaults.removeObject(forKey: "SUSkippedMajorSubreleaseVersion")
            }
            let controller = makeController(defaults: defaults, signatureResult: failure, updater: fakeUpdater)
            var events: [HostRemoteUpdateEvent] = []
            controller.onRemoteEvent = { events.append($0) }
            #expect(controller.startRemoteCheck() == nil)
            controller.handleProbedUpdateFound(candidate: signedCandidate)
            controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
            #expect(controller.startRemoteInstall(expected: target) == nil)
            try await waitUntilMain { fakeUpdater.checkForUpdatesInBackgroundCalls == 1 }
            controller.handleWillDownloadUpdate()
            #expect(controller.handleDownloadedUpdate(isDeltaUpdate: false) == true)
            let stalled = controller.handleSilentInstallReadyForQuit(candidate: target) {}
            #expect(stalled == false)
            #expect(fakeUpdater.automaticallyDownloadsUpdates == false)
            controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
            #expect(fakeUpdater.checkForUpdatesCalls == 1)
            controller.userDriver?.handleRemoteUpdateFound(stage: .installing) { _ in }
            controller.handleUpdateCycleFinished(updateCheck: .updates, error: nil)
            #expect(defaults.string(forKey: "SUSkippedVersion") == "10000800")
            #expect(defaults.string(forKey: "SUSkippedMajorVersion") == "3.0.0")
            #expect(defaults.string(forKey: "SUSkippedMajorSubreleaseVersion") == "30000001")
            #expect(events.contains(.failed(.signatureInvalid)))
        }
    }

    @Test("Cancel during preflight avoids Sparkle staging and userDriver preserves all skip prefs on cleanup")
    func cancelDuringExtractionKeepsRemoteModeAndSkipsReadyCallback() throws {
        let (suiteName, defaults) = try makeTempDefaults(tag: "cancel-skip-prefs")
        defer { cleanupDefaults(suiteName, defaults: defaults) }
        defaults.set("10000900", forKey: "SUSkippedVersion")
        defaults.set("2.0.0", forKey: "SUSkippedMajorVersion")
        defaults.set("20000001", forKey: "SUSkippedMajorSubreleaseVersion")

        let fakeUpdater = FakeSparkleUpdater()
        fakeUpdater.onCheckForUpdates = {
            defaults.removeObject(forKey: "SUSkippedVersion")
            defaults.removeObject(forKey: "SUSkippedMajorVersion")
            defaults.removeObject(forKey: "SUSkippedMajorSubreleaseVersion")
        }
        let controller = makeController(
            defaults: defaults,
            holdPreflight: { try? await Task.sleep(for: .seconds(5)) },
            updater: fakeUpdater
        )
        let candidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        #expect(controller.startRemoteCheck() == nil)
        controller.handleProbedUpdateFound(candidate: candidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        #expect(controller.cancelRemoteUpdate() == true)
        #expect(fakeUpdater.checkForUpdatesInBackgroundCalls == 0)

        controller.userDriver?.beginRemoteSession(.cancellingInstaller)
        fakeUpdater.checkForUpdates()
        var readyChoice: SPUUserUpdateChoice?
        controller.userDriver?.showReady(toInstallAndRelaunch: { readyChoice = $0 })
        #expect(readyChoice == .skip)
        var cleanupChoice: SPUUserUpdateChoice?
        controller.userDriver?.handleRemoteUpdateFound(stage: .installing) { cleanupChoice = $0 }
        #expect(cleanupChoice == .skip)
        defaults.set("10001002", forKey: "SUSkippedVersion")
        controller.handleUpdateCycleFinished(updateCheck: .updates, error: nil)
        #expect(controller.userDriver?.mode == .local)
        #expect(defaults.string(forKey: "SUSkippedVersion") == "10000900")
        #expect(defaults.string(forKey: "SUSkippedMajorVersion") == "2.0.0")
        #expect(defaults.string(forKey: "SUSkippedMajorSubreleaseVersion") == "20000001")
    }

    @Test("Sparkle failure after relaunch handoff clears remote state and triggers recovery")
    func sparkleFailureAfterRelaunchHandoffResetsControllerState() async throws {
        let fakeUpdater = FakeSparkleUpdater()
        let controller = makeController(defaults: nil, updater: fakeUpdater)
        controller.onBeforeRelaunch = { _, _ in true }
        let reportedFailure = Mutex<HostUpdateFailureReason?>(nil)
        controller.onRelaunchHandoffFailed = { reason in
            reportedFailure.withLock { $0 = reason }
        }
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let candidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        #expect(controller.startRemoteCheck() == nil)
        controller.handleProbedUpdateFound(candidate: candidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { fakeUpdater.checkForUpdatesInBackgroundCalls == 1 }
        controller.handleWillDownloadUpdate()
        #expect(controller.handleDownloadedUpdate(isDeltaUpdate: false) == true)
        controller.handleWillExtractUpdate()
        #expect(controller.handleSilentInstallReadyForQuit(candidate: target) {} == true)
        try await waitUntilMain { controller.didStartRelaunchHandoff == true }

        let relaunchError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.relaunchError.rawValue))
        controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: relaunchError)

        #expect(controller.didStartRelaunchHandoff == false)
        #expect(controller.remotePhase == .idle)
        #expect(controller.userDriver?.mode == .local)
        try await waitUntilMain { reportedFailure.withLock { $0 } == .installFailed }
    }

    @Test("Tampered Sparkle download is purged before extraction and blocks staging")
    func tamperedSparkleDownloadPurgesTokenDirAndBlocksStaging() async throws {
        let fakeUpdater = FakeSparkleUpdater()
        let controller = makeController(defaults: nil, persistentDownloadValid: false, updater: fakeUpdater)
        var events: [HostRemoteUpdateEvent] = []
        controller.onRemoteEvent = { events.append($0) }
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let candidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        #expect(controller.startRemoteCheck() == nil)
        controller.handleProbedUpdateFound(candidate: candidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        try await waitUntilMain { fakeUpdater.checkForUpdatesInBackgroundCalls == 1 }
        controller.handleWillDownloadUpdate()
        #expect(controller.handleDownloadedUpdate(isDeltaUpdate: false) == false)
        #expect(controller.allowSparkleRelaunch == false)
        #expect(controller.deferredHandoffFailureReason == .signatureInvalid)
        #expect(controller.handleSilentInstallReadyForQuit(candidate: target) {} == false)
        controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
        #expect(fakeUpdater.checkForUpdatesCalls == 1)
        controller.handleUpdateCycleFinished(updateCheck: .updates, error: nil)
        #expect(events.contains(.failed(.signatureInvalid)))
    }
}

private extension HostRemoteUpdateSparkleTests {
    func makeController(
        defaults: UserDefaults?,
        needsAdmin: Bool = false,
        signatureResult: HostUpdateSignatureVerificationResult = .verified,
        persistentDownloadValid: Bool = true,
        preflightOutcome: HostUpdatePreflightOutcome = .verified(archiveSHA256: Data(repeating: 0x11, count: 32)),
        holdPreflight: (@Sendable () async -> Void)? = nil,
        updater: FakeSparkleUpdater
    ) -> SparkleHostUpdateController {
        let availability = HostUpdateAvailability.ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        )
        let controller = SparkleHostUpdateController(
            availability: availability,
            defaultIncludesBeta: false,
            entitlementMode: .storeKitManaged,
            userDefaults: defaults,
            authChecker: StubSparkleAuthChecker(needsAdmin: needsAdmin),
            signatureVerifier: StubSparkleSignatureVerifier(
                result: signatureResult,
                persistentDownloadValid: persistentDownloadValid
            ),
            preflightVerifier: StubPreflightVerifier(outcome: preflightOutcome, holdGate: holdPreflight),
            updaterOverride: updater
        )
        controller.onBeforeRelaunch = { _, _ in true }
        controller.onFinishRelaunchTeardown = { _ in }
        return controller
    }

    func makeCandidate(edSignatureBase64: String?) -> SparkleUpdateCandidate {
        SparkleUpdateCandidate(
            displayVersion: "1.0.2",
            buildVersion: "10001002",
            releaseNotesHTML: "<p>Bug fixes</p>",
            installationType: "application",
            isInformationOnly: false,
            edSignatureBase64: edSignatureBase64,
            fileURL: URL(string: "https://vetro.comonad.co.uk/releases/VetroHost-1.0.2.zip")
        )
    }

    func makeTempDefaults(tag: String) throws -> (String, UserDefaults) {
        let suiteName = "uk.co.comonad.vetro.host.test-sparkle-\(tag)-\(UUID().uuidString)"
        return try (suiteName, #require(UserDefaults(suiteName: suiteName)))
    }

    func cleanupDefaults(_ suiteName: String, defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: suiteName)
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suiteName).plist")
        try? FileManager.default.removeItem(at: plistURL)
    }
}
