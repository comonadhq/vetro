import Foundation
import Observation

@MainActor
@Observable
final class HostAppLifecycleStore {
    let releaseVersion: HostReleaseVersion
    private let updateController: any HostUpdateControlling
    private let launchAtStartupManager: any HostLaunchAtStartupManaging

    private(set) var canCheckForUpdates: Bool
    private(set) var automaticallyChecksForUpdates: Bool
    private(set) var includesBetaUpdates: Bool
    private(set) var launchAtStartupStatus: HostLaunchAtStartupStatus
    private(set) var lastLifecycleError: String?

    var versionDisplayString: String {
        releaseVersion.displayString
    }

    var updateAvailability: HostUpdateAvailability {
        updateController.availability
    }

    var isLaunchAtStartupEnabled: Bool {
        launchAtStartupStatus.isEnabled
    }

    var needsStartupApprovalGuidance: Bool {
        launchAtStartupStatus == .requiresApproval
    }

    init(
        releaseVersion: HostReleaseVersion,
        updateController: any HostUpdateControlling,
        launchAtStartupManager: any HostLaunchAtStartupManaging
    ) {
        self.releaseVersion = releaseVersion
        self.updateController = updateController
        self.launchAtStartupManager = launchAtStartupManager
        canCheckForUpdates = updateController.canCheckForUpdates
        automaticallyChecksForUpdates = updateController.automaticallyChecksForUpdates
        includesBetaUpdates = updateController.includesBetaChannel
        launchAtStartupStatus = launchAtStartupManager.status

        updateController.onCanCheckForUpdatesChange = { [weak self] nextValue in
            self?.canCheckForUpdates = nextValue
        }
    }

    func checkForUpdates() {
        guard canCheckForUpdates else {
            return
        }
        lastLifecycleError = nil
        updateController.checkForUpdates()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        updateController.automaticallyChecksForUpdates = enabled
        automaticallyChecksForUpdates = updateController.automaticallyChecksForUpdates
    }

    func setIncludesBetaUpdates(_ enabled: Bool) {
        updateController.includesBetaChannel = enabled
        includesBetaUpdates = updateController.includesBetaChannel
    }

    func setLaunchAtStartup(_ enabled: Bool) {
        lastLifecycleError = nil
        do {
            launchAtStartupStatus = try launchAtStartupManager.setEnabled(enabled)
        } catch {
            launchAtStartupStatus = launchAtStartupManager.refreshStatus()
            lastLifecycleError = error.userMessage
        }
    }

    func refreshLaunchAtStartupStatus() {
        launchAtStartupStatus = launchAtStartupManager.refreshStatus()
        if launchAtStartupStatus != .requiresApproval {
            lastLifecycleError = nil
        }
    }
}
