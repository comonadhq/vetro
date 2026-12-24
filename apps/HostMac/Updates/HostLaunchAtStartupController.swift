import Foundation
import ServiceManagement

enum HostLaunchAtStartupStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable

    var isEnabled: Bool {
        self == .enabled
    }
}

enum LaunchAtStartupError: Error, Equatable, Sendable {
    case registrationFailed(String)
    case unregistrationFailed(String)

    var userMessage: String {
        switch self {
        case .registrationFailed:
            "Vetro cannot start with the Mac. Allow it in System Settings > General > Login Items."
        case .unregistrationFailed:
            "Vetro still starts with the Mac. Turn it off in System Settings > General > Login Items."
        }
    }
}

protocol LoginItemService {
    var status: SMAppService.Status { get }

    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

@MainActor
protocol HostLaunchAtStartupManaging: AnyObject {
    var status: HostLaunchAtStartupStatus { get }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus
    func refreshStatus() -> HostLaunchAtStartupStatus
}

@MainActor
final class SystemLaunchAtStartupManager: HostLaunchAtStartupManaging {
    static let keeperBundle = Bundle(url: Bundle.main.bundleURL.appending(
        path: "Contents/Library/LoginItems/VetroKeeper.app"
    ))
    static let keeperIdentifier = keeperBundle?.bundleIdentifier ?? "uk.co.comonad.vetro.host.keeper"

    private let keeper: any LoginItemService
    private let earlierItem: any LoginItemService

    init(
        keeper: any LoginItemService = SMAppService
            .loginItem(identifier: SystemLaunchAtStartupManager.keeperIdentifier),
        earlierItem: any LoginItemService = SMAppService.mainApp
    ) {
        self.keeper = keeper
        self.earlierItem = earlierItem
    }

    var status: HostLaunchAtStartupStatus {
        let isEarlierItemInUse = earlierItem.status == .enabled && keeper.status != .requiresApproval
        return Self.mapStatus(isEarlierItemInUse ? .enabled : keeper.status)
    }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        if enabled {
            try register()
        } else {
            try unregister(keeper)
            try unregister(earlierItem)
        }
        return status
    }

    private func register() throws(LaunchAtStartupError) {
        do {
            if keeper.status != .enabled {
                try keeper.register()
            }
        } catch {
            guard keeper.status == .requiresApproval else {
                throw .registrationFailed(error.localizedDescription)
            }
        }
        try retireEarlierItem()
    }

    private func retireEarlierItem() throws(LaunchAtStartupError) {
        if keeper.status == .enabled {
            try unregister(earlierItem)
        }
    }

    private func unregister(_ item: any LoginItemService) throws(LaunchAtStartupError) {
        guard item.status == .enabled || item.status == .requiresApproval else {
            return
        }
        do {
            try item.unregister()
        } catch {
            throw .unregistrationFailed(error.localizedDescription)
        }
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        try? retireEarlierItem()
        return status
    }

    private static func mapStatus(_ serviceStatus: SMAppService.Status) -> HostLaunchAtStartupStatus {
        switch serviceStatus {
        case .enabled:
            .enabled
        case .notRegistered:
            .disabled
        case .requiresApproval:
            .requiresApproval
        case .notFound:
            .unavailable
        @unknown default:
            .unavailable
        }
    }
}

@MainActor
final class InertLaunchAtStartupManager: HostLaunchAtStartupManaging {
    private(set) var status: HostLaunchAtStartupStatus

    init(status: HostLaunchAtStartupStatus = .disabled) {
        self.status = status
    }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        status = enabled ? .enabled : .disabled
        return status
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        status
    }
}
