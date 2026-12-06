import SwiftUI

private let palette = KitPalette.standard

struct PrivacyLockOverlayView: View {
    let store: WorkspaceStore
    @State private var isUnlocking = false

    var body: some View {
        ZStack {
            palette.canvas.color
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image("VetroMarkLight")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 88, height: 88)
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityHidden(true)

                Text("Vetro Locked")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)

                Text(statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                if store.faceIDLockController.isLocked {
                    Button {
                        triggerUnlock()
                    } label: {
                        Label(
                            isUnlocking ? "Verifying Face ID..." : "Unlock with Face ID",
                            systemImage: "faceid"
                        )
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 220, minHeight: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(KitTint.blue.color)
                    .controlSize(.large)
                    .disabled(isUnlocking)
                    .padding(.top, 14)
                }
            }
            .padding(24)
        }
        .accessibilityIdentifier("workspace.privacyLockOverlay")
    }

    private var statusMessage: String {
        switch store.faceIDLockController.lastAuthOutcome {
        case .cancelled:
            "Face ID was cancelled. Desktop frames remain hidden until unlocked."
        case let .unavailable(reason), let .failed(reason):
            reason
        case .authenticated, .none:
            "Desktop preview is hidden while locked."
        }
    }

    private func triggerUnlock() {
        guard !isUnlocking else {
            return
        }
        isUnlocking = true
        Task {
            defer { isUnlocking = false }
            _ = await store.unlockWithFaceID()
        }
    }
}
