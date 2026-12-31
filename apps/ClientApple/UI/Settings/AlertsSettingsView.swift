import SwiftUI

struct AlertsSettingsView: View {
    let store: WorkspaceStore
    @Environment(\.openURL) private var openURL

    private var isReady: Bool {
        store.alerts.hasArrived
    }

    var body: some View {
        KitScrollPage {
            KitSection(footer: problem) {
                FunctionSwitch(
                    .macAlerts,
                    block: store.block(of: .macAlerts),
                    isOn: Binding(
                        get: { store.alerts.isOn },
                        set: { isOn in Task { await store.setAlerts(isOn) } }
                    )
                )
                if store.alerts.isDenied {
                    KitActionRow(title: "Open Settings") { AppSettings.url.map { openURL($0) } }
                }
            }
            if store.alerts.isOn {
                KitSection(footer: "An alert never shows the name of the Mac or the request. You answer in Vetro.") {
                    KitRow(
                        glyph: KitRowGlyph(
                            systemImage: isReady ? "checkmark.circle.fill" : "desktopcomputer",
                            tint: isReady ? .green : .blue
                        ),
                        title: isReady ? "Your Mac sends alerts to this device." : "One more step on your Mac",
                        subtitle: isReady ? nil : """
                        In Vetro there, open Settings, then Approvals, and turn on Alert My Phone. \
                        Both devices need the same Apple Account.
                        """,
                        trailing: { EmptyView() }
                    )
                    .accessibilityIdentifier("settings.alerts.macStep")
                }
            }
        }
    }

    private var problem: LocalizedStringResource? {
        if store.alerts.isUnavailable {
            return "Vetro couldn’t update alerts in iCloud. Check your connection and try again."
        }
        return store.alerts.isDenied ? "Allow notifications for Vetro. Then turn this on again." : nil
    }
}

struct AlertOfferCard: View {
    let store: WorkspaceStore

    var body: some View {
        if store.offersAlerts {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "bell.badge.fill", tint: .blue),
                    title: "Hear from your Mac when Vetro is closed?",
                    subtitle: "This device can tell you that a Mac needs an answer. The alert hides the request.",
                    trailing: { EmptyView() }
                )
                KitActionRow(title: "Turn On Alerts") {
                    store.closeAlertOffer()
                    store.openAlertSettings()
                    Task { await store.setAlerts(true) }
                }
                .accessibilityIdentifier("alerts.offer")
                KitActionRow(title: "Not Now", action: store.closeAlertOffer)
            }
        }
    }
}
