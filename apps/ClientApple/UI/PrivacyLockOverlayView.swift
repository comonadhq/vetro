import SwiftUI

private let palette = KitPalette.standard

struct PrivacyLockOverlayView: View {
    let store: WorkspaceStore
    @State private var isUnlocking = false

    private var presentation: BiometryPresentation {
        store.faceIDLockController.lockPresentation
    }

    var body: some View {
        ZStack {
            palette.canvas.color
                .ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView {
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

                        statusMessageText
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)

                        if store.approvals.inbox.shown?.phase == .asking {
                            Text("A Mac waits for your answer. Unlock Vetro to see it.")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.textPrimary.color)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }

                        if store.faceIDLockController.isLocked {
                            Button {
                                triggerUnlock()
                            } label: {
                                Label(
                                    isUnlocking ? presentation.verifyingButtonTitle : presentation.unlockButtonTitle,
                                    systemImage: presentation.systemImage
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
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("workspace.privacyLockOverlay")
    }

    private var statusMessageText: Text {
        switch store.faceIDLockController.lastAuthOutcome {
        case .cancelled:
            Text(presentation.cancelledMessage)
        case let .unavailable(reason), let .failed(reason):
            Text(verbatim: reason)
        case .authenticated, .none:
            Text("Desktop preview is hidden while locked.")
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
