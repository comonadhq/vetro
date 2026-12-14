import SwiftUI

struct SecuritySettingsView: View {
    let store: WorkspaceStore

    private var presentation: BiometryPresentation {
        store.faceIDLockController.lockPresentation
    }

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
                header: "App Lock",
                footer: "When enabled, Vetro hides the Mac preview in the App Switcher and asks to unlock on return."
            ) {
                KitRow(
                    glyph: KitRowGlyph(systemImage: presentation.systemImage, tint: .green),
                    title: presentation.toggleTitle
                ) {
                    Toggle(
                        String(localized: presentation.toggleTitle),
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
                    .labelsHidden()
                    .disabled(
                        store.faceIDLockController.isLocked
                            || store.faceIDLockController.isAuthenticating
                            || (!store.faceIDLockController.isLockEnabled && !store.faceIDLockController
                                .canUseBiometrics)
                    )
                }
            }

            KitSection(header: "Session Protection") {
                KitValueRow(title: "Transport Encryption", value: "Noise IKpsk2")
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
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        verbatimTitle: authFailureMessage
                    )
                }
            }
        }
    }
}
