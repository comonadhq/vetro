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
                footer: "When enabled, Vetro hides the Mac preview in the App Switcher and asks to unlock on return."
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
