import Foundation
import Sparkle
import Synchronization

@MainActor
protocol HostUpdateControlling: AnyObject {
    var availability: HostUpdateAvailability { get }
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    var includesBetaChannel: Bool { get set }
    var onCanCheckForUpdatesChange: ((Bool) -> Void)? { get set }

    func checkForUpdates()
}

@MainActor
final class SparkleHostUpdateController: NSObject, HostUpdateControlling, SPUUpdaterDelegate {
    private static let betaChannelDefaultsKey = "uk.co.comonad.vetro.host.updates.includeBeta"

    let availability: HostUpdateAvailability
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?

    private let userDefaults: UserDefaults?
    private let betaChannelLock: Mutex<Bool>
    private var updaterController: SPUStandardUpdaterController?
    private var canCheckObservation: NSKeyValueObservation?
    private(set) var canCheckForUpdates = false

    var automaticallyChecksForUpdates: Bool {
        get {
            updaterController?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            updaterController?.updater.automaticallyChecksForUpdates = newValue
        }
    }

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
        availability: HostUpdateAvailability,
        defaultIncludesBeta: Bool,
        userDefaults: UserDefaults? = .standard
    ) {
        self.availability = availability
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

        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        updaterController = controller
        canCheckForUpdates = controller.updater.canCheckForUpdates
        canCheckObservation = controller.updater.observe(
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
        guard canCheckForUpdates, let updaterController else {
            return
        }
        updaterController.checkForUpdates(nil)
    }

    nonisolated func allowedChannels(for _: SPUUpdater) -> Set<String> {
        let includeBeta = betaChannelLock.withLock { $0 }
        let channel: HostUpdateChannel = includeBeta ? .beta : .stable
        return channel.allowedSparkleChannels
    }
}
