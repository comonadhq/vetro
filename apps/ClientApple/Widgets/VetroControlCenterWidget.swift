import AppIntents
import SwiftUI
import WidgetKit

struct VetroControlCenterConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Vetro Quick Connect"
    static let description = IntentDescription("Choose the computer that this control opens.")

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?
}

struct VetroControlCenterValueProvider: AppIntentControlValueProvider {
    func previewValue(configuration: VetroControlCenterConfiguration) -> WidgetHostSnapshot? {
        resolveHost(configuration: configuration)
    }

    func currentValue(configuration: VetroControlCenterConfiguration) async throws -> WidgetHostSnapshot? {
        resolveHost(configuration: configuration)
    }

    private func resolveHost(configuration: VetroControlCenterConfiguration) -> WidgetHostSnapshot? {
        let payload = WidgetSnapshotStore().loadRecovering()
        return payload.resolveConfiguredHost(selectedID: configuration.host?.id)
    }
}

struct VetroControlCenterWidget: ControlWidget {
    static let kind = "uk.co.comonad.vetro.control.connect"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: VetroControlCenterValueProvider()
        ) { host in
            ControlWidgetButton(action: LaunchVetroControlIntent(host: host.map(WidgetHostEntity.init(snapshot:)))) {
                Label {
                    Text(verbatim: WidgetPrivacyCopy.controlCenterText(for: host))
                } icon: {
                    Image(systemName: (host?.kind ?? .desktop).systemImage)
                }
                .accessibilityLabel(Text(verbatim: WidgetPrivacyCopy.controlCenterAccessibilityLabel(for: host)))
            }
            .disabled(host == nil)
        }
        .displayName("Connect to a Computer")
        .description("Opens Vetro with the screen of a computer.")
    }
}

struct VetroControlCenterPowerConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Lock or Sleep a Computer"
    static let description = IntentDescription("Choose a paired computer, then Lock or Sleep.")

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?

    @Parameter(title: "Power Action", default: .lock)
    var action: HostPowerControlAction
}

struct VetroControlCenterPowerValue: Sendable {
    let host: WidgetHostSnapshot?
    let action: HostPowerControlAction
}

struct VetroControlCenterPowerValueProvider: AppIntentControlValueProvider {
    func previewValue(configuration: VetroControlCenterPowerConfiguration) -> VetroControlCenterPowerValue {
        resolveValue(configuration: configuration)
    }

    func currentValue(configuration: VetroControlCenterPowerConfiguration) async throws
        -> VetroControlCenterPowerValue {
        resolveValue(configuration: configuration)
    }

    private func resolveValue(configuration: VetroControlCenterPowerConfiguration) -> VetroControlCenterPowerValue {
        let payload = WidgetSnapshotStore().loadRecovering()
        let host = payload.resolveExplicitHost(selectedID: configuration.host?.id)
        return VetroControlCenterPowerValue(host: host, action: configuration.action)
    }
}

struct VetroControlCenterPowerWidget: ControlWidget {
    static let kind = "uk.co.comonad.vetro.control.power"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: VetroControlCenterPowerValueProvider()
        ) { value in
            ControlWidgetButton(
                action: RunHostPowerControlIntent(
                    host: value.host.map(WidgetHostEntity.init(snapshot:)),
                    action: value.action
                )
            ) {
                Label {
                    Text(WidgetPrivacyCopy.controlCenterPowerText(for: value.action))
                } icon: {
                    Image(systemName: value.action == .lock ? "lock.fill" : "moon.fill")
                }
                .accessibilityLabel(Text(WidgetPrivacyCopy.controlCenterPowerAccessibilityLabel(for: value.action)))
            }
            .disabled(value.host == nil)
        }
        .displayName("Lock or Sleep a Computer")
        .description("Opens Vetro, then locks a computer or puts it to sleep.")
    }
}
