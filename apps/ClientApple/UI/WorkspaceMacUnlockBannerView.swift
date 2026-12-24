import SwiftUI

private let palette = KitPalette.standard

struct WorkspaceMacUnlockBannerView: View {
    let store: WorkspaceStore

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: store.macUnlockState.isInProgress ? "faceid" : "lock.fill")
                .foregroundStyle(KitTint.blue.color)
                .accessibilityHidden(true)
            Text(store.macUnlockState.isInProgress ? "Unlocking Mac..." : "Mac is locked")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
            Spacer(minLength: 4)
            if store.macUnlockState.isInProgress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Unlock") {
                    Task { _ = await store.requestBiometricMacUnlock() }
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(KitTint.blue.color)
                .accessibilityIdentifier("workspace.macUnlockButton")
                .home(.unlockMac)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .accessibilityIdentifier("workspace.macUnlockBanner")
    }
}
