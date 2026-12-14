import CoreProtocol
import Foundation
import Sparkle
import Synchronization

@MainActor
protocol HostUpdateControlling: AnyObject {
    var availability: HostUpdateAvailability { get }
    var canCheckForUpdates: Bool { get }
    var includesBetaChannel: Bool { get set }
    var onCanCheckForUpdatesChange: ((Bool) -> Void)? { get set }

    func checkForUpdates()
}

@MainActor
protocol SparkleUpdaterSessionDriving: AnyObject {
    var canCheckForUpdates: Bool { get }
    var sessionInProgress: Bool { get }
    var allowsAutomaticUpdates: Bool { get }
    var automaticallyDownloadsUpdates: Bool { get set }

    func checkForUpdates()
    func checkForUpdateInformation()
    func checkForUpdatesInBackground()
}

extension SPUUpdater: SparkleUpdaterSessionDriving {}

@MainActor
final class SparkleHostUpdateController: NSObject, HostUpdateControlling, HostRemoteUpdateDriving {
    enum RemotePhase: Equatable {
        case idle
        case probingCheck
        case awaitingInstallApproval(SparkleUpdateCandidate, HostUpdateVersionInfo)
        case silentInstalling(expected: HostUpdateVersionInfo)
        case cancellingStagedInstaller
    }

    private static let betaChannelDefaultsKey = "uk.co.comonad.vetro.host.updates.includeBeta"

    let currentVersion: HostReleaseVersion
    let availability: HostUpdateAvailability
    let entitlementMode: EntitlementMode
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?
    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)?
    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)?

    var isBusyWithLocalUpdate: Bool {
        guard let updater, let userDriver else {
            return false
        }
        return updater.sessionInProgress && !userDriver.isRemoteActive
    }

    private let hostBundleURL: URL
    private let hostBundleIdentifier: String
    private let authChecker: any HostUpdateInstallAuthorizationChecking
    private let signatureVerifier: any HostUpdateSignatureVerifying
    private let userDefaults: UserDefaults?
    private let betaChannelLock: Mutex<Bool>
    private(set) var userDriver: DualModeSparkleUserDriver?
    private var updater: (any SparkleUpdaterSessionDriving)?
    private var canCheckObservation: NSKeyValueObservation?
    private(set) var canCheckForUpdates = false

    private(set) var remotePhase: RemotePhase = .idle
    private(set) var didStartRelaunchHandoff = false
    private var didCancelRemote = false
    private var didEmitTerminalRemoteEvent = false
    private var allowSparkleRelaunch = false
    private var needsCancelStagedInstaller = false
    private var installStartedAt: Date?
    private var expectedEdSignatureBase64: String?
    private var savedAutoDownloadSetting: Bool?
    private var pendingImmediateInstall: SendableRelaunchBox?
    private var relaunchPrepTask: Task<Void, Never>?

    var includesBetaChannel: Bool {
        get {
            betaChannelLock.withLock { $0 }
        }
        set {
            betaChannelLock.withLock { $0 = newValue }
            userDefaults?.set(newValue, forKey: Self.betaChannelDefaultsKey)
        }
    }

    init(
        currentVersion: HostReleaseVersion = HostReleaseVersion.from(infoDictionary: Bundle.main.infoDictionary),
        availability: HostUpdateAvailability,
        defaultIncludesBeta: Bool,
        entitlementMode: EntitlementMode = .buildDefault,
        userDefaults: UserDefaults? = .standard,
        hostBundle: Bundle = .main,
        authChecker: any HostUpdateInstallAuthorizationChecking = SystemHostUpdateAuthChecker(),
        signatureVerifier: any HostUpdateSignatureVerifying = SystemHostUpdateSignatureVerifier(),
        updaterOverride: (any SparkleUpdaterSessionDriving)? = nil
    ) {
        self.currentVersion = currentVersion
        self.availability = availability
        self.entitlementMode = entitlementMode
        self.userDefaults = userDefaults
        hostBundleURL = hostBundle.bundleURL
        hostBundleIdentifier = hostBundle.bundleIdentifier ?? "uk.co.comonad.vetro.host"
        self.authChecker = authChecker
        self.signatureVerifier = signatureVerifier
        let initialBeta = if let userDefaults, userDefaults.object(forKey: Self.betaChannelDefaultsKey) != nil {
            userDefaults.bool(forKey: Self.betaChannelDefaultsKey)
        } else {
            defaultIncludesBeta
        }
        betaChannelLock = Mutex(initialBeta)
        super.init()

        guard availability.isReady else {
            return
        }

        let driver = DualModeSparkleUserDriver(hostBundle: hostBundle, userDefaults: userDefaults)
        wireUserDriverCallbacks(driver)
        userDriver = driver

        if let updaterOverride {
            updater = updaterOverride
            canCheckForUpdates = updaterOverride.canCheckForUpdates
            return
        }

        let sparkleUpdater = SPUUpdater(
            hostBundle: hostBundle,
            applicationBundle: hostBundle,
            userDriver: driver,
            delegate: self
        )
        updater = sparkleUpdater
        do {
            try sparkleUpdater.start()
        } catch {
            return
        }
        canCheckForUpdates = sparkleUpdater.canCheckForUpdates
        canCheckObservation = sparkleUpdater.observe(
            \.canCheckForUpdates,
            options: [.new]
        ) { [weak self] _, change in
            guard let nextValue = change.newValue else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                self.canCheckForUpdates = nextValue
                self.onCanCheckForUpdatesChange?(nextValue)
            }
        }
    }

    func checkForUpdates() {
        guard canCheckForUpdates, let updater, let userDriver, !userDriver.isRemoteActive else {
            return
        }
        userDriver.beginLocalSession()
        updater.checkForUpdates()
    }

    func startRemoteCheck() -> HostUpdateFailureReason? {
        if let unavailable = HostUpdatePolicy.unavailabilityReason(
            for: availability,
            entitlementMode: entitlementMode
        ) {
            return unavailable
        }
        guard let updater, let userDriver else {
            return .unconfigured
        }
        if remotePhase != .idle || userDriver.isRemoteActive || updater.sessionInProgress {
            return .busy
        }
        remotePhase = .probingCheck
        didCancelRemote = false
        didEmitTerminalRemoteEvent = false
        didStartRelaunchHandoff = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        userDriver.beginRemoteSession(.probing)
        onRemoteEvent?(.checking)
        updater.checkForUpdateInformation()
        return nil
    }

    func startRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        if let unavailable = HostUpdatePolicy.unavailabilityReason(
            for: availability,
            entitlementMode: entitlementMode
        ) {
            return unavailable
        }
        guard let updater, let userDriver else {
            return .unconfigured
        }
        guard case let .awaitingInstallApproval(candidate, staged) = remotePhase,
              staged == expected
        else {
            return .versionMismatch
        }
        if updater.sessionInProgress {
            return .busy
        }
        guard updater.allowsAutomaticUpdates else {
            finishRemoteFlowAndRestoreSettings()
            return .unconfigured
        }
        if authChecker.requiresAdminAuthorization(
            bundlePath: hostBundleURL.path,
            installationType: candidate.installationType
        ) {
            finishRemoteFlowAndRestoreSettings()
            return .requiresAdminAuth
        }
        guard SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(candidate.edSignatureBase64) else {
            finishRemoteFlowAndRestoreSettings()
            return .signatureInvalid
        }
        savedAutoDownloadSetting = updater.automaticallyDownloadsUpdates
        updater.automaticallyDownloadsUpdates = true
        installStartedAt = Date()
        expectedEdSignatureBase64 = candidate.edSignatureBase64
        remotePhase = .silentInstalling(expected: staged)
        didCancelRemote = false
        didEmitTerminalRemoteEvent = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        userDriver.beginRemoteSession(.silentInstall)
        updater.checkForUpdatesInBackground()
        return nil
    }

    @discardableResult
    func cancelRemoteUpdate() -> Bool {
        guard remotePhase != .idle || userDriver?.isRemoteActive == true else {
            return false
        }
        didCancelRemote = true
        relaunchPrepTask?.cancel()
        relaunchPrepTask = nil
        if let handler = pendingImmediateInstall {
            pendingImmediateInstall = nil
            allowSparkleRelaunch = false
            needsCancelStagedInstaller = true
            handler.invoke()
            return true
        }
        if case .awaitingInstallApproval = remotePhase, updater?.sessionInProgress != true {
            finishRemoteFlowAndRestoreSettings()
            return true
        }
        return true
    }

    func handleProbedUpdateFound(candidate: SparkleUpdateCandidate) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        guard !candidate.isInformationOnly,
              !candidate.isMajorUpgrade,
              candidate.installationType.lowercased() == "application",
              let version = try? HostUpdateVersionInfo(
                  version: candidate.displayVersion,
                  build: candidate.buildVersion
              )
        else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.installFailed))
            return
        }
        guard SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(candidate.edSignatureBase64) else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.signatureInvalid))
            return
        }
        let notes = HostRemoteUpdateReleaseNotes.sanitize(candidate.releaseNotesHTML ?? "")
        guard let available = try? HostUpdateAvailableInfo(available: version, releaseNotesSummary: notes) else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.installFailed))
            return
        }
        remotePhase = .awaitingInstallApproval(candidate, version)
        onRemoteEvent?(.available(available))
    }

    func handleProbedUpdateNotFound(error: NSError) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        didEmitTerminalRemoteEvent = true
        remotePhase = .idle
        if SparkleErrorClassifier.isUpToDateNoUpdateError(error) {
            onRemoteEvent?(.upToDate)
        } else {
            onRemoteEvent?(.unavailable(.installFailed))
        }
    }

    func handleSilentInstallReadyForQuit(
        candidate: HostUpdateVersionInfo,
        installHandler: @escaping @Sendable () -> Void
    ) -> Bool {
        guard case let .silentInstalling(expected) = remotePhase else {
            return false
        }
        guard !didCancelRemote, candidate == expected else {
            needsCancelStagedInstaller = true
            return false
        }
        guard verifyDualSignature(for: expected) else {
            needsCancelStagedInstaller = true
            didEmitTerminalRemoteEvent = true
            onRemoteEvent?(.failed(.signatureInvalid))
            return false
        }
        onRemoteEvent?(.readyToInstall(expected))
        onRemoteEvent?(.installing(expected))
        pendingImmediateInstall = SendableRelaunchBox(installHandler)
        relaunchPrepTask?.cancel()
        relaunchPrepTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let allowed = await self.onBeforeRelaunch?(expected) ?? false
            guard let boxedHandler = self.pendingImmediateInstall else {
                return
            }
            self.pendingImmediateInstall = nil
            if !Task.isCancelled, !self.didCancelRemote, allowed {
                self.allowSparkleRelaunch = true
                self.didStartRelaunchHandoff = true
                boxedHandler.invoke()
            } else {
                self.allowSparkleRelaunch = false
                self.needsCancelStagedInstaller = true
                boxedHandler.invoke()
            }
        }
        return true
    }

    func handleUpdateCycleFinished(updateCheck: SPUUpdateCheck, error: NSError?) {
        guard remotePhase != .idle || userDriver?.isRemoteActive == true else {
            return
        }
        if needsCancelStagedInstaller, let updater, let userDriver {
            needsCancelStagedInstaller = false
            remotePhase = .cancellingStagedInstaller
            userDriver.beginRemoteSession(.cancellingInstaller)
            updater.checkForUpdates()
            return
        }
        if case .awaitingInstallApproval = remotePhase,
           updateCheck == .updateInformation,
           !didCancelRemote {
            return
        }
        if let error, !didEmitTerminalRemoteEvent, !didStartRelaunchHandoff, !didCancelRemote {
            let reason = SparkleErrorClassifier.failureReason(for: error)
            didEmitTerminalRemoteEvent = true
            finishRemoteFlowAndRestoreSettings()
            if error.domain == SUSparkleErrorDomain,
               error.code == Int(SUError.noUpdateError.rawValue),
               SparkleErrorClassifier.isUpToDateNoUpdateError(error) {
                onRemoteEvent?(.upToDate)
            } else {
                onRemoteEvent?(.failed(reason))
            }
            return
        }
        if !didStartRelaunchHandoff {
            finishRemoteFlowAndRestoreSettings()
        }
    }

    private func wireUserDriverCallbacks(_ driver: DualModeSparkleUserDriver) {
        driver.onSilentInstallAuthRequired = { [weak self] in
            guard let self, !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
                return
            }
            self.didEmitTerminalRemoteEvent = true
            self.onRemoteEvent?(.failed(.requiresAdminAuth))
        }
        driver.onUnexpectedRemoteStageFailure = { [weak self] reason in
            guard let self, !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
                return
            }
            self.didEmitTerminalRemoteEvent = true
            self.onRemoteEvent?(.failed(reason))
        }
    }

    private func finishRemoteFlowAndRestoreSettings() {
        relaunchPrepTask?.cancel()
        relaunchPrepTask = nil
        pendingImmediateInstall = nil
        if let saved = savedAutoDownloadSetting, let updater {
            updater.automaticallyDownloadsUpdates = saved
        }
        savedAutoDownloadSetting = nil
        remotePhase = .idle
        didCancelRemote = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        installStartedAt = nil
        expectedEdSignatureBase64 = nil
        userDriver?.endRemoteSession()
    }

    private func verifyDualSignature(for expected: HostUpdateVersionInfo) -> Bool {
        guard case let .ready(_, publicEDKeyBase64) = availability,
              let edSignature = expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(edSignature)
        else {
            return false
        }
        let input = HostUpdateStagedVerificationInput(
            expectedVersion: expected,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: hostBundleIdentifier,
            minimumModifiedAt: installStartedAt ?? Date()
        )
        return signatureVerifier.verifyStagedUpdate(input) == .verified
    }
}

extension SparkleHostUpdateController: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for _: SPUUpdater) -> Set<String> {
        let includeBeta = betaChannelLock.withLock { $0 }
        let channel: HostUpdateChannel = includeBeta ? .beta : .stable
        return channel.allowedSparkleChannels
    }

    func updater(_: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard let userDriver, userDriver.isRemoteActive else {
            return
        }
        let allowed = switch remotePhase {
        case .idle:
            false
        case .probingCheck:
            updateCheck == .updateInformation
        case .awaitingInstallApproval:
            false
        case .silentInstalling:
            updateCheck == .updatesInBackground
        case .cancellingStagedInstaller:
            updateCheck == .updates
        }
        if !allowed {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.installationCanceledError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Deferred while remote update session is active."]
            )
        }
    }

    func updater(_: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        handleProbedUpdateFound(candidate: SparkleUpdateCandidate(item: item))
    }

    func updaterDidNotFindUpdate(_: SPUUpdater, error: any Error) {
        handleProbedUpdateNotFound(error: error as NSError)
    }

    func updater(
        _: SPUUpdater,
        shouldProceedWithUpdate item: SUAppcastItem,
        updateCheck _: SPUUpdateCheck
    ) throws {
        guard case let .silentInstalling(expected) = remotePhase else {
            return
        }
        if didCancelRemote {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.installationCanceledError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Remote update was cancelled."]
            )
        }
        let candidate = try? HostUpdateVersionInfo(
            version: item.displayVersionString,
            build: item.versionString
        )
        guard candidate == expected,
              !item.isInformationOnlyUpdate,
              !item.isMajorUpgrade,
              item.installationType.lowercased() == "application",
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(
                  SparkleUpdateCandidate(item: item).edSignatureBase64
              )
        else {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.validationError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Appcast item no longer matches expected release."]
            )
        }
    }

    func updater(_: SPUUpdater, willDownloadUpdate _: SUAppcastItem, with _: NSMutableURLRequest) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.downloading(progressPercent: 0))
        }
    }

    func updater(_: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            if let downloadedSignature = SparkleUpdateCandidate(item: item).edSignatureBase64 {
                expectedEdSignatureBase64 = downloadedSignature
            }
            onRemoteEvent?(.downloading(progressPercent: 100))
        }
    }

    func updater(_: SPUUpdater, willExtractUpdate _: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.extracting(progressPercent: 0))
        }
    }

    func updater(_: SPUUpdater, didExtractUpdate _: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.extracting(progressPercent: 100))
        }
    }

    func updater(
        _: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        guard let candidate = try? HostUpdateVersionInfo(
            version: item.displayVersionString,
            build: item.versionString
        ) else {
            needsCancelStagedInstaller = true
            return false
        }
        let boxed = SendableRelaunchBox(immediateInstallHandler)
        return handleSilentInstallReadyForQuit(candidate: candidate) {
            Task { @MainActor in
                boxed.invoke()
            }
        }
    }

    func updaterShouldRelaunchApplication(_: SPUUpdater) -> Bool {
        guard userDriver?.isRemoteActive == true else {
            return true
        }
        return allowSparkleRelaunch
    }

    func updater(_: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        handleUpdateCycleFinished(updateCheck: updateCheck, error: error as NSError?)
    }
}

private final class SendableRelaunchBox: @unchecked Sendable {
    private let block: () -> Void

    init(_ block: @escaping () -> Void) {
        self.block = block
    }

    @MainActor
    func invoke() {
        block()
    }
}
