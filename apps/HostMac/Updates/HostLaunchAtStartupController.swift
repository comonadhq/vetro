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
        case let .registrationFailed(detail):
            "Could not enable Launch at Startup: \(detail)"
        case let .unregistrationFailed(detail):
            "Could not disable Launch at Startup: \(detail)"
        }
    }
}

@MainActor
protocol HostLaunchAtStartupManaging: AnyObject {
    var status: HostLaunchAtStartupStatus { get }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus
    func refreshStatus() -> HostLaunchAtStartupStatus
}

@MainActor
final class SystemLaunchAtStartupManager: HostLaunchAtStartupManaging {
    var status: HostLaunchAtStartupStatus {
        Self.mapStatus(SMAppService.mainApp.status)
    }

    func setEnabled(_ enabled: Bool) throws(LaunchAtStartupError) -> HostLaunchAtStartupStatus {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            if enabled {
                throw .registrationFailed(error.localizedDescription)
            }
            throw .unregistrationFailed(error.localizedDescription)
        }
        return status
    }

    func refreshStatus() -> HostLaunchAtStartupStatus {
        status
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
