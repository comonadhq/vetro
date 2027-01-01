import CoreProtocol
import Foundation
import NetworkAdapters

@MainActor
final class HostAlertSettings {
    private static let key = "uk.co.comonad.vetro.host.approvalAlerts"

    private let defaults: UserDefaults?
    private(set) var isOn: Bool

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        isOn = defaults?.bool(forKey: Self.key) ?? false
    }

    func turn(_ isOn: Bool) {
        self.isOn = isOn
        defaults?.set(isOn, forKey: Self.key)
    }
}

@MainActor
struct HostAlertServices {
    let settings: HostAlertSettings
    let sender: any ApprovalAlertSending

    static func live(defaults: UserDefaults) -> Self {
        Self(settings: HostAlertSettings(defaults: defaults), sender: CloudAlertSender.live(defaults: defaults))
    }

    static func inMemory() -> Self {
        Self(settings: HostAlertSettings(), sender: NoAlertSender())
    }
}

@MainActor
final class AlertRound {
    let alertID: UUID
    let isTest: Bool
    var recordIDs: [UUID] = []
    var hasArrived = false
    var isSent = false

    init(alertID: UUID = UUID(), isTest: Bool = false) {
        self.alertID = alertID
        self.isTest = isTest
    }

    var canBringAPhone: Bool {
        hasArrived || !isSent
    }

    func reasonForNoPhone(isOver: Bool) -> ApprovalNotAsked {
        if hasArrived {
            isOver ? .nobodyConnected : .noDevice
        } else {
            isSent && !recordIDs.isEmpty ? .alertNotSent : .noDevice
        }
    }
}

struct ActivePasswordPromptAlert: Equatable, Sendable {
    let window: Int
    let alertID: UUID
}

struct HostAlertState {
    static let timeToConnect = Duration.seconds(60)
    static let timeForAll = Duration.seconds(140)

    let services: HostAlertServices
    var isOn: Bool
    var waiting: AlertRound?
    var activePasswordPromptAlert: ActivePasswordPromptAlert?
    var isWaiting: Bool { waiting != nil }
    var recent = SlidingWindow(limit: 5, length: .seconds(600))

    @MainActor
    init(services: HostAlertServices) {
        self.services = services
        isOn = services.settings.isOn
    }

    @MainActor
    var canSend: Bool {
        isOn && services.sender.route == .ready
    }
}
