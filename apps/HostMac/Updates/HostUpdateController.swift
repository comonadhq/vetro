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
final class SparkleHostUpdateController: NSObject, HostUpdateControlling, HostRemoteUpdateDriving, SPUUpdaterDelegate {
    private static let betaChannelDefaultsKey = "uk.co.comonad.vetro.host.updates.includeBeta"

    let currentVersion: HostReleaseVersion
    let availability: HostUpdateAvailability
    let entitlementMode: EntitlementMode
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?

    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)? {
        get { userDriver?.onRemoteEvent }
        set { userDriver?.onRemoteEvent = newValue }
    }

    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)? {
        get { userDriver?.onBeforeRelaunch }
        set { userDriver?.onBeforeRelaunch = newValue }
    }

    var isBusyWithLocalUpdate: Bool {
        guard let updater, let userDriver else {
            return false
        }
        return updater.sessionInProgress && !userDriver.isRemoteActive
    }

    private let userDefaults: UserDefaults?
    private let betaChannelLock: Mutex<Bool>
    private var userDriver: DualModeSparkleUserDriver?
    private var updater: SPUUpdater?
    private var canCheckObservation: NSKeyValueObservation?
    private(set) var canCheckForUpdates = false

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
        authChecker: any HostUpdateInstallAuthorizationChecking = SystemHostUpdateAuthChecker()
    ) {
        self.currentVersion = currentVersion
        self.availability = availability
        self.entitlementMode = entitlementMode
        self.userDefaults = userDefaults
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

        let driver = DualModeSparkleUserDriver(hostBundle: hostBundle, authChecker: authChecker)
        let sparkleUpdater = SPUUpdater(
            hostBundle: hostBundle,
            applicationBundle: hostBundle,
            userDriver: driver,
            delegate: self
        )
        userDriver = driver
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
        if userDriver.isRemoteActive || updater.sessionInProgress || !updater.canCheckForUpdates {
            return .busy
        }
        userDriver.beginRemoteSession()
        updater.checkForUpdates()
        return nil
    }

    func startRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        if let unavailable = HostUpdatePolicy.unavailabilityReason(
            for: availability,
            entitlementMode: entitlementMode
        ) {
            return unavailable
        }
        guard let userDriver else {
            return .unconfigured
        }
        return userDriver.approveRemoteInstall(expected: expected)
    }

    @discardableResult
    func cancelRemoteUpdate() -> Bool {
        userDriver?.cancelRemoteSession() ?? false
    }

    nonisolated func allowedChannels(for _: SPUUpdater) -> Set<String> {
        let includeBeta = betaChannelLock.withLock { $0 }
        let channel: HostUpdateChannel = includeBeta ? .beta : .stable
        return channel.allowedSparkleChannels
    }

    func updater(_: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if let userDriver, userDriver.isRemoteActive, updateCheck != .updates {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.installationCanceledError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Deferred while remote update session is active."]
            )
        }
    }

    func updater(
        _: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard let userDriver else {
            return false
        }
        let nonIsolatedHandler = SendableRelaunchBox(installHandler)
        return userDriver.postponeRemoteRelaunchIfNeeded(for: item) {
            Task { @MainActor in
                nonIsolatedHandler.invoke()
            }
        }
    }

    func updater(_: SPUUpdater, didFinishUpdateCycleFor _: SPUUpdateCheck, error: (any Error)?) {
        userDriver?.handleUpdateCycleFinished(error: error as NSError?)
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
