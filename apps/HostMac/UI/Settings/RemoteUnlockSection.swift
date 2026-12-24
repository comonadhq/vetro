import SwiftUI

private let palette = KitPalette.standard

struct RemoteUnlockStatusPresentation: Equatable, Sendable {
    let glyphSystemImage: String
    let isWarning: Bool
    let subtitle: String
    let noticeMessage: String?
    let showsRetryEraseAction: Bool
}

struct RemoteUnlockSection: View {
    let controller: HostSessionController

    @State private var isShowingSetupSheet = false
    @State private var isWorking = false

    static func statusPresentation(for state: HostBiometricUnlockState) -> RemoteUnlockStatusPresentation {
        if state.hasPendingErase {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "exclamationmark.triangle.fill",
                isWarning: true,
                subtitle: "Off, pending Keychain erase. Vetro could not delete the stored Mac password yet "
                    + "and will retry automatically.",
                noticeMessage: state.lastErrorMessage
                    ?? "Keychain erase is still pending. Vetro will retry deleting the stored Mac password "
                    + "until it succeeds.",
                showsRetryEraseAction: true
            )
        }
        if state.isReady {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "lock.open.fill",
                isWarning: false,
                subtitle: "Enabled. Paired iPhones can request a Lock Screen unlock after fresh biometrics.",
                noticeMessage: state.lastErrorMessage,
                showsRetryEraseAction: false
            )
        }
        if state.isEnabled {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "lock.fill",
                isWarning: false,
                subtitle: "Enabled, but no Mac password is stored in Keychain. Turn off and set up again.",
                noticeMessage: state.lastErrorMessage,
                showsRetryEraseAction: false
            )
        }
        return RemoteUnlockStatusPresentation(
            glyphSystemImage: "lock.fill",
            isWarning: false,
            subtitle: "Off. This Mac stores no login password.",
            noticeMessage: state.lastErrorMessage,
            showsRetryEraseAction: false
        )
    }

    var body: some View {
        let presentation = Self.statusPresentation(for: controller.biometricUnlock)
        KitSectionHeader(title: "Remote Lock Screen Unlock")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: presentation.glyphSystemImage,
                    tint: presentation.isWarning ? .orange : (controller.biometricUnlock.isReady ? .green : .gray)
                ),
                title: "Unlock With iPhone Biometrics",
                subtitle: presentation.subtitle
            ) {
                actionControl(presentation: presentation)
            }
            if let noticeMessage = presentation.noticeMessage {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                    title: "Remote Unlock Notice",
                    subtitle: noticeMessage
                )
            }
        }
        KitFooter(
            text: "Optional and off by default. Your Mac login password stays only in this Mac's Keychain, "
                + "never leaves this Mac, requires a fresh iPhone Face ID or Touch ID approval, "
                + "and erases when you turn this off or revoke any paired device, "
                + "retrying automatically if Keychain is unavailable."
        )
        .sheet(isPresented: $isShowingSetupSheet) {
            RemoteUnlockSetupSheet(controller: controller)
                .presentationPreventsAppTermination(false)
        }
    }

    @ViewBuilder
    private func actionControl(presentation: RemoteUnlockStatusPresentation) -> some View {
        if presentation.showsRetryEraseAction {
            Button("Retry Erase") {
                isWorking = true
                Task {
                    _ = await controller.retryPendingUnlockPasswordErase()
                    isWorking = false
                }
            }
            .buttonStyle(.kit(.destructive))
            .disabled(isWorking)
        } else if controller.biometricUnlock.isEnabled {
            Button("Turn Off & Erase Password") {
                isWorking = true
                Task {
                    _ = await controller.disableRemoteUnlock()
                    isWorking = false
                }
            }
            .buttonStyle(.kit(.destructive))
            .disabled(isWorking)
        } else {
            Button("Turn On...") {
                isShowingSetupSheet = true
            }
            .buttonStyle(.kit(.prominent))
            .disabled(isWorking)
        }
    }
}

@MainActor
@Observable
final class RemoteUnlockDraft {
    var password = ""
    var confirmation = ""

    var isComplete: Bool {
        !password.isEmpty && password == confirmation
    }

    func clear() {
        password = ""
        confirmation = ""
    }
}

struct RemoteUnlockSetupSheet: View {
    let controller: HostSessionController
    @State var draft = RemoteUnlockDraft()

    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enable Remote Lock Screen Unlock")
                .font(.headline)

            Text(
                "Enter your macOS login password to store it in this Mac's local Keychain. "
                    + "Vetro never sends your password to your iPhone or iCloud. "
                    + "Turning this off or revoking any paired device erases the stored password "
                    + "and retries automatically if Keychain is unavailable."
            )
            .font(.subheadline)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                SecureField("Mac login password", text: $draft.password)
                    .textFieldStyle(.roundedBorder)
                SecureField("Confirm Mac login password", text: $draft.confirmation)
                    .textFieldStyle(.roundedBorder)
            }

            if !draft.confirmation.isEmpty, draft.password != draft.confirmation {
                Text("Passwords do not match.")
                    .font(.footnote)
                    .foregroundStyle(palette.textDestructive.color)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(palette.textDestructive.color)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.kit())
                .disabled(isSaving)

                Button("Save to Mac Keychain") {
                    savePassword()
                }
                .buttonStyle(.kit(.prominent))
                .disabled(!draft.isComplete || isSaving)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onDisappear {
            draft.clear()
        }
    }

    private func savePassword() {
        let candidate = draft.password
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await controller.enableRemoteUnlock(password: candidate)
                dismiss()
            } catch {
                errorMessage = "Could not save password to this Mac's Keychain."
                isSaving = false
            }
        }
    }
}
