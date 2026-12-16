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
