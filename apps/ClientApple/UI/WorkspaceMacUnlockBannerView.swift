import SwiftUI

struct WorkspaceMacUnlockBannerView: View {
    let store: WorkspaceStore

    var body: some View {
        let isInProgress = store.macUnlockState.isInProgress
        KitBanner {
            KitBannerSymbol(systemImage: isInProgress ? "faceid" : "lock.fill")
        } message: {
            Text(isInProgress ? "Unlocking Mac..." : "Mac is locked")
        } actions: {
            if isInProgress {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44, height: 44)
            } else {
                KitBannerButton(title: "Unlock", tint: KitTint.blue.color) {
                    Task { _ = await store.requestBiometricMacUnlock() }
                }
                .accessibilityIdentifier("workspace.macUnlockButton")
                .home(.unlockMac)
            }
        }
        .accessibilityIdentifier("workspace.macUnlockBanner")
    }
}
