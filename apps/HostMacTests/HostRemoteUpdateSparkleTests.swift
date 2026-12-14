import CoreProtocol
import CryptoKit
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
    func verifyStagedUpdate(_: HostUpdateStagedVerificationInput) -> HostUpdateSignatureVerificationResult {
        result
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

    @Test("SparkleHostUpdateController drives silent probe and background install without desktop UI")
    func sparkleControllerUsesSilentProbeAndBackgroundInstall() async throws {
        let (suiteName, defaults) = try makeTempDefaults(tag: "silent")
        defer { cleanupDefaults(suiteName, defaults: defaults) }

        let fakeUpdater = FakeSparkleUpdater()
        let controller = makeController(defaults: defaults, updater: fakeUpdater)
        var events: [HostRemoteUpdateEvent] = []
        controller.onRemoteEvent = { events.append($0) }
        controller.onBeforeRelaunch = { _ in true }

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
        #expect(fakeUpdater.checkForUpdatesInBackgroundCalls == 1)
        #expect(fakeUpdater.checkForUpdatesCalls == 0)
        #expect(fakeUpdater.automaticallyDownloadsUpdates == true)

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
    func sparkleControllerMapsPreflightAndDeferredAuthorizationDenials() throws {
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

        var downloadedChoice: SPUUserUpdateChoice?
        authFallbackController.userDriver?.handleRemoteUpdateFound(stage: .downloaded) { downloadedChoice = $0 }
        #expect(downloadedChoice == .skip)
        #expect(authEvents.contains(.failed(.requiresAdminAuth)))
        defaults.set("10001002", forKey: "SUSkippedVersion")
        authFallbackController.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
        #expect(defaults.object(forKey: "SUSkippedVersion") == nil)
        #expect(authFallbackUpdater.automaticallyDownloadsUpdates == false)
        #expect(authFallbackController.userDriver?.mode == .local)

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

    @Test("Dual signature verifier requires both Ed25519 and Developer ID checks")
    func dualSignatureVerifierRequiresBothEd25519AndDeveloperID() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-s2-sig-\(UUID().uuidString)", isDirectory: true)
        let stageDir = tempRoot.appendingPathComponent("STAGE0001", isDirectory: true)
        let appContents = stageDir
            .appendingPathComponent("EXTR0001/VetroHost.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: appContents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "uk.co.comonad.vetro.host",
            "CFBundleShortVersionString": "1.0.2",
            "CFBundleVersion": "10001002"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
        try plistData.write(to: appContents.appendingPathComponent("Info.plist"))

        let archiveBytes = Data("signed-vetro-archive-payload".utf8)
        let archiveURL = stageDir.appendingPathComponent("release.zip")
        try archiveBytes.write(to: archiveURL)

        let signingKey = Curve25519.Signing.PrivateKey()
        let validSig = try signingKey.signature(for: archiveBytes).base64EncodedString()
        let validPubKey = signingKey.publicKey.rawRepresentation.base64EncodedString()
        let wrongPubKey = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")

        let baseInput = HostUpdateStagedVerificationInput(
            expectedVersion: target,
            expectedEdPublicKeyBase64: validPubKey,
            expectedEdSignatureBase64: validSig,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host",
            minimumModifiedAt: Date().addingTimeInterval(-10)
        )
        let bothPass = SystemHostUpdateSignatureVerifier(
            installationRootOverride: tempRoot,
            codeSignatureChecker: { _, _, _ in true }
        )
        #expect(bothPass.verifyStagedUpdate(baseInput) == .verified)

        let wrongKeyInput = HostUpdateStagedVerificationInput(
            expectedVersion: target,
            expectedEdPublicKeyBase64: wrongPubKey,
            expectedEdSignatureBase64: validSig,
            hostBundleURL: Bundle.main.bundleURL,
            hostBundleIdentifier: "uk.co.comonad.vetro.host",
            minimumModifiedAt: Date().addingTimeInterval(-10)
        )
        #expect(bothPass.verifyStagedUpdate(wrongKeyInput) == .rejectedEd25519)

        let devIDFail = SystemHostUpdateSignatureVerifier(
            installationRootOverride: tempRoot,
            codeSignatureChecker: { _, _, _ in false }
        )
        #expect(devIDFail.verifyStagedUpdate(baseInput) == .rejectedDeveloperID)
        #expect(SystemHostUpdateSignatureVerifier(installationRootOverride: tempRoot)
            .verifyStagedUpdate(baseInput) == .rejectedDeveloperID)

        try Data("tampered-vetro-archive-payload".utf8).write(to: archiveURL)
        #expect(bothPass.verifyStagedUpdate(baseInput) == .rejectedEd25519)
    }

    @Test("SparkleHostUpdateController aborts and cleans up when either signature check fails")
    func sparkleControllerAbortsWhenEitherSignatureCheckFails() throws {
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
            let beforeRelaunchCalled = Mutex(false)
            controller.onRemoteEvent = { events.append($0) }
            controller.onBeforeRelaunch = { _ in
                beforeRelaunchCalled.withLock { $0 = true }
                return true
            }
            #expect(controller.startRemoteCheck() == nil)
            controller.handleProbedUpdateFound(candidate: signedCandidate)
            controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
            #expect(controller.startRemoteInstall(expected: target) == nil)
            let stalled = controller.handleSilentInstallReadyForQuit(candidate: target) {}
            #expect(stalled == false)
            #expect(beforeRelaunchCalled.withLock { $0 } == false)
            #expect(events.contains(.failed(.signatureInvalid)))
            controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
            #expect(fakeUpdater.checkForUpdatesCalls == 1)
            controller.userDriver?.handleRemoteUpdateFound(stage: .installing) { _ in }
            controller.handleUpdateCycleFinished(updateCheck: .updates, error: nil)
            #expect(defaults.string(forKey: "SUSkippedVersion") == "10000800")
            #expect(defaults.string(forKey: "SUSkippedMajorVersion") == "3.0.0")
            #expect(defaults.string(forKey: "SUSkippedMajorSubreleaseVersion") == "30000001")
        }
    }

    @Test("Cancel during silent install keeps remote mode and cleans up staged installer headlessly")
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
        let controller = makeController(defaults: defaults, updater: fakeUpdater)
        let candidate = makeCandidate(edSignatureBase64: Data(repeating: 0x55, count: 64).base64EncodedString())
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        #expect(controller.startRemoteCheck() == nil)
        controller.handleProbedUpdateFound(candidate: candidate)
        controller.handleUpdateCycleFinished(updateCheck: .updateInformation, error: nil)
        #expect(controller.startRemoteInstall(expected: target) == nil)
        fakeUpdater.sessionInProgress = true

        #expect(controller.cancelRemoteUpdate() == true)
        #expect(controller.userDriver?.mode == .remote)

        var readyChoice: SPUUserUpdateChoice?
        controller.userDriver?.showReady(toInstallAndRelaunch: { readyChoice = $0 })
        #expect(readyChoice == .skip)
        #expect(controller.userDriver?.mode == .remote)

        let stalledAfterCancel = controller.handleSilentInstallReadyForQuit(candidate: target) {}
        #expect(stalledAfterCancel == false)
        controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: nil)
        #expect(fakeUpdater.checkForUpdatesCalls == 1)
        #expect(controller.userDriver?.mode == .remote)

        var cleanupChoice: SPUUserUpdateChoice?
        controller.userDriver?.handleRemoteUpdateFound(stage: .installing) { cleanupChoice = $0 }
        #expect(cleanupChoice == .skip)
        defaults.set("10001002", forKey: "SUSkippedVersion")
        controller.handleUpdateCycleFinished(updateCheck: .updates, error: nil)
        #expect(controller.userDriver?.mode == .local)
        #expect(fakeUpdater.automaticallyDownloadsUpdates == false)
        #expect(defaults.string(forKey: "SUSkippedVersion") == "10000900")
        #expect(defaults.string(forKey: "SUSkippedMajorVersion") == "2.0.0")
        #expect(defaults.string(forKey: "SUSkippedMajorSubreleaseVersion") == "20000001")
    }
}

extension HostRemoteUpdateSparkleTests {
    @Test("Sparkle failure after relaunch handoff clears remote state and triggers recovery")
    func sparkleFailureAfterRelaunchHandoffResetsControllerState() async throws {
        let fakeUpdater = FakeSparkleUpdater()
        let controller = makeController(defaults: nil, updater: fakeUpdater)
        controller.onBeforeRelaunch = { _ in true }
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

        let invoked = Mutex(false)
        #expect(controller.handleSilentInstallReadyForQuit(candidate: target) {
            invoked.withLock { $0 = true }
        } == true)
        try await waitUntilMain { invoked.withLock { $0 } }
        #expect(controller.didStartRelaunchHandoff == true)

        let relaunchError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.relaunchError.rawValue))
        controller.handleUpdateCycleFinished(updateCheck: .updatesInBackground, error: relaunchError)

        #expect(controller.didStartRelaunchHandoff == false)
        #expect(controller.remotePhase == .idle)
        #expect(controller.userDriver?.mode == .local)
        try await waitUntilMain { reportedFailure.withLock { $0 } == .installFailed }
    }
}

private extension HostRemoteUpdateSparkleTests {
    func makeController(
        defaults: UserDefaults?,
        needsAdmin: Bool = false,
        signatureResult: HostUpdateSignatureVerificationResult = .verified,
        updater: FakeSparkleUpdater
    ) -> SparkleHostUpdateController {
        let availability = HostUpdateAvailability.ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        )
        return SparkleHostUpdateController(
            availability: availability,
            defaultIncludesBeta: false,
            entitlementMode: .storeKitManaged,
            userDefaults: defaults,
            authChecker: StubSparkleAuthChecker(needsAdmin: needsAdmin),
            signatureVerifier: StubSparkleSignatureVerifier(result: signatureResult),
            updaterOverride: updater
        )
    }

    func makeCandidate(edSignatureBase64: String?) -> SparkleUpdateCandidate {
        SparkleUpdateCandidate(
            displayVersion: "1.0.2",
            buildVersion: "10001002",
            releaseNotesHTML: "<p>Bug fixes</p>",
            installationType: "application",
            isInformationOnly: false,
            edSignatureBase64: edSignatureBase64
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
