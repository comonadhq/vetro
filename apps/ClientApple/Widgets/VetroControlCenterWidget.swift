import AppIntents
import SwiftUI
import WidgetKit

struct VetroControlCenterConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Vetro Quick Connect"
    static let description = IntentDescription("Choose a paired Host to open quickly.")

    @Parameter(title: "Host")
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
                    Image(systemName: "desktopcomputer")
                }
                .accessibilityLabel(Text(verbatim: WidgetPrivacyCopy.controlCenterAccessibilityLabel(for: host)))
            }
            .disabled(host == nil)
        }
        .displayName("Connect to Host")
        .description("Open Vetro to connect to a paired Host.")
    }
}

struct VetroControlCenterPowerConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Host Power Action"
    static let description = IntentDescription("Choose a paired Host and a Lock or Sleep action.")

    @Parameter(title: "Host")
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
        let host = payload.resolveConfiguredHost(selectedID: configuration.host?.id)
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
        .displayName("Host Power Action")
        .description("Lock or sleep a paired Host without opening a Session.")
    }
}
