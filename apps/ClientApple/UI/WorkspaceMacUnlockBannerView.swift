import SwiftUI

private let palette = KitPalette.standard

struct WorkspaceMacUnlockBannerView: View {
    let store: WorkspaceStore

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isInProgress = store.macUnlockState.isInProgress
        let needsCheck = store.needsBiometricCheckForMacAction
        let biometry = store.faceIDLockController.lockPresentation

        if dynamicTypeSize.isAccessibilitySize {
            KitBanner {
                KitBannerSymbol(
                    systemImage: isInProgress
                        ? (needsCheck ? biometry.systemImage : "lock.open.fill")
                        : "lock.fill"
                )
            } message: {
                Text(isInProgress ? "Unlocking Mac..." : "Mac is locked")
            } actions: {
                if isInProgress {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 44, height: 44)
                } else {
                    unlockButton(needsCheck: needsCheck, biometry: biometry, accessibilityLayout: true)
                }
            }
            .accessibilityIdentifier("workspace.macUnlockBanner")
        } else {
            HStack(spacing: 12) {
                KitGlyphTile(
                    systemImage: isInProgress
                        ? (needsCheck ? biometry.systemImage : "lock.open.fill")
                        : "lock.fill",
                    tint: .blue,
                    size: 32
                )
                VStack(alignment: .leading, spacing: 1) {
                    if isInProgress {
                        Text("Unlocking Mac...")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary.color)
                            .lineLimit(1)
                    } else {
                        Text("\(store.macDisplayName) is locked")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary.color)
                            .lineLimit(1)
                        Text(needsCheck ? biometry.unlockButtonTitle : "Tap Unlock to open your Mac.")
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary.color)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

                if isInProgress {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 44, height: 34)
                } else {
                    unlockButton(needsCheck: needsCheck, biometry: biometry, accessibilityLayout: false)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 560)
            .glassEffect(
                .regular.tint(palette.barButton.color),
                in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KitMetrics.cardRadius, style: .continuous)
                    .strokeBorder(palette.divider.color, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace.macUnlockBanner")
        }
    }

    @ViewBuilder
    private func unlockButton(
        needsCheck: Bool,
        biometry: BiometryPresentation,
        accessibilityLayout: Bool
    ) -> some View {
        let action: () -> Void = { Task { _ = await store.requestBiometricMacUnlock() } }
        Group {
            if accessibilityLayout {
                KitBannerButton(title: "Unlock", tint: palette.textConsent.color, action: action)
            } else {
                KitTap(action: action) {
                    HStack(spacing: 5) {
                        if needsCheck {
                            Image(systemName: biometry.systemImage)
                                .font(.caption.weight(.semibold))
                        }
                        Text("Unlock")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 34)
                    .background(KitButtonFill.consent.color(), in: .capsule)
                    .contentShape(.capsule)
                }
            }
        }
        .accessibilityLabel(Text(needsCheck ? biometry.unlockButtonTitle : "Unlock"))
        .accessibilityIdentifier("workspace.macUnlockButton")
        .home(.unlockMac)
    }
}
