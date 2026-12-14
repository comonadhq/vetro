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
    var onRelaunchHandoffFailed: (@MainActor (HostUpdateFailureReason) async -> Void)?

    var isBusyWithLocalUpdate: Bool {
        guard let updater, let userDriver else {
            return false
        }
        return updater.sessionInProgress && !userDriver.isRemoteActive
    }

    let hostBundleURL: URL
    let hostBundleIdentifier: String
    private let authChecker: any HostUpdateInstallAuthorizationChecking
    let signatureVerifier: any HostUpdateSignatureVerifying
    private let userDefaults: UserDefaults?
    let betaChannelLock: Mutex<Bool>
    var userDriver: DualModeSparkleUserDriver?
    var updater: (any SparkleUpdaterSessionDriving)?
    private var canCheckObservation: NSKeyValueObservation?
    private(set) var canCheckForUpdates = false

    var remotePhase: RemotePhase = .idle
    var didStartRelaunchHandoff = false
    var didCancelRemote = false
    var didEmitTerminalRemoteEvent = false
    var allowSparkleRelaunch = false
    var needsCancelStagedInstaller = false
    var installStartedAt: Date?
    var expectedEdSignatureBase64: String?
    var savedAutoDownloadSetting: Bool?
    var pendingImmediateInstall: SendableRelaunchBox?
    var relaunchPrepTask: Task<Void, Never>?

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
            restoreAutoDownloadSettingIfSaved()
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
}
