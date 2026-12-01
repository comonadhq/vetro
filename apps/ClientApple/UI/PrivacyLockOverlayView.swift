import SwiftUI

struct PrivacyLockOverlayView: View {
    let store: WorkspaceStore
    @State private var isUnlocking = false

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "faceid")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(Color.accentColor)

                Text("Vetro Locked")
                    .font(.title3.weight(.semibold))

                Text(statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
                        .frame(minWidth: 180)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isUnlocking)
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
