import SwiftUI

struct SecuritySettingsView: View {
    let store: WorkspaceStore

    var body: some View {
        KitScrollPage {
            KitSection(
                header: "App Lock",
                footer: "When enabled, Vetro hides the Mac preview in the App Switcher and asks to unlock on return."
            ) {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "faceid", tint: .green),
                    title: "Face ID Lock"
                ) {
                    Toggle(
                        "Face ID Lock",
                        isOn: Binding(
                            get: { store.faceIDLockController.isLockEnabled },
                            set: { _ = store.faceIDLockController.setLockEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .disabled(
                        store.faceIDLockController.isLocked
                            ||
                            (!store.faceIDLockController.isLockEnabled && !store.faceIDLockController
                                .canUseBiometrics)
                    )
                }
            }

            KitSection(header: "Session Protection") {
                KitValueRow(title: "Transport Encryption", value: "Noise IKpsk2")
                KitValueRow(title: "App Lock Status", value: store.faceIDLockController.isLockEnabled ? "On" : "Off")
            }

            if case let .unavailable(reason) = store.faceIDLockController.lastAuthOutcome {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        title: reason
                    )
                }
            }
        }
    }
}
