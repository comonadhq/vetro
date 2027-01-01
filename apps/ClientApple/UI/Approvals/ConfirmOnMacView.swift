import SwiftUI

struct ConfirmOnMacView: View {
    let store: WorkspaceStore
    var onStart: () -> Void = {}

    var body: some View {
        if store.biometricReconfirmState.isWaitingForMac {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(store.biometryQuestionOnMac)
                    .font(.subheadline)
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("biometry.waitsForMac")
        } else if store.canOfferBiometricReconfirm {
            KitPrimaryButton(
                title: "Confirm on Mac",
                systemImage: store.faceIDLockController.lockPresentation.systemImage,
                role: .action
            ) {
                onStart()
                Task { _ = await store.requestBiometricReconfirm() }
            }
            .accessibilityIdentifier("biometry.confirmOnMac")
        }
    }
}
