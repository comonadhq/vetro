import SwiftUI

struct SecuritySettingsView: View {
    let store: WorkspaceStore

    private var authFailureMessage: String? {
        switch store.faceIDLockController.lastAuthOutcome {
        case let .unavailable(reason), let .failed(reason):
            reason
        case .cancelled, .authenticated, .none:
            nil
        }
    }

    var body: some View {
        KitScrollPage {
            KitSection(
                footer: "The app switcher never shows your Macs, also when App Lock is off."
            ) {
                FunctionSwitch(
                    .appLock,
                    block: store.block(of: .appLock),
                    isOn: Binding(
                        get: { store.faceIDLockController.isLockEnabled },
                        set: { nextValue in
                            if nextValue {
                                _ = store.faceIDLockController.enableLock()
                            } else {
                                Task {
                                    _ = await store.disableAppLockWithFaceID()
                                }
                            }
                        }
                    )
                )
                .disabled(store.faceIDLockController.isLocked || store.faceIDLockController.isAuthenticating)
            }

            if store.alerts.isInThisBuild {
                alerts
            }

            KitSection(
                header: "Confirm Mac Actions",
                footer: store.macActionBiometricPolicy.summary
            ) {
                ForEach(MacActionBiometricPolicy.allCases, id: \.self) { policy in
                    KitRow(
                        glyph: KitRowGlyph(
                            systemImage: policyGlyph(for: policy),
                            tint: policyTint(for: policy)
                        ),
                        title: policy.title,
                        action: { store.setMacActionBiometricPolicy(policy) },
                        trailing: {
                            if store.macActionBiometricPolicy == policy {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(KitPalette.standard.textAction.color)
                                    .accessibilityLabel("Selected")
                            }
                        }
                    )
                    .accessibilityIdentifier("settings.confirmMacActions.\(policy.rawValue)")
                }
            }

            KitSection(header: "Session Protection") {
                FunctionSwitch(
                    .confirmWindowButtons,
                    block: store.block(of: .confirmWindowButtons),
                    isOn: Binding(
                        get: { store.jobs.confirmation.isOn },
                        set: { store.setWindowConfirmation($0) }
                    )
                )
                KitValueRow(title: "Encryption", value: "Always on, end to end")
                KitValueRow(title: "App Lock Status", value: store.faceIDLockController.isLockEnabled ? "On" : "Off")
            }

            KitSection(header: ClientLegalLinks.sectionTitle) {
                ForEach(ClientLegalLinks.securitySettingsLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }

            if let authFailureMessage {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                        verbatimTitle: authFailureMessage
                    )
                }
            }
        }
    }

    private var alertFooter: LocalizedStringResource {
        if store.alerts.isUnavailable {
            return "Vetro couldn’t update alerts in iCloud. Check your connection and try again."
        }
        if store.alerts.isDenied {
            return "Notifications are off for Vetro. Turn them on in the Settings app, and then turn this on again."
        }
        return "Use the same Apple Account on both devices. Alerts hide the Mac name and request. Answer in Vetro."
    }

    private var alerts: some View {
        KitSection(footer: alertFooter) {
            FunctionSwitch(
                .macAlerts,
                block: store.block(of: .macAlerts),
                isOn: Binding(
                    get: { store.alerts.isOn },
                    set: { isOn in Task { await store.setAlerts(isOn) } }
                )
            )
        }
    }

    private func policyGlyph(for policy: MacActionBiometricPolicy) -> String {
        switch policy {
        case .oncePerSession: store.faceIDLockController.lockPresentation.systemImage
        case .off: "hand.tap.fill"
        case .everyAction: "lock.shield.fill"
        }
    }

    private func policyTint(for policy: MacActionBiometricPolicy) -> KitTint {
        switch policy {
        case .oncePerSession: .blue
        case .off: .green
        case .everyAction: .indigo
        }
    }
}
