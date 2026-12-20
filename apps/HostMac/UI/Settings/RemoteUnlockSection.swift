import SwiftUI

private let palette = KitPalette.standard

struct RemoteUnlockSection: View {
    let controller: HostSessionController

    @State private var isShowingSetupSheet = false
    @State private var isWorking = false

    var body: some View {
        KitSectionHeader(title: "Remote Lock Screen Unlock")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: controller.biometricUnlock.isReady ? "lock.open.fill" : "lock.fill",
                    tint: controller.biometricUnlock.isReady ? .green : .gray
                ),
                title: "Unlock With iPhone Biometrics",
                subtitle: statusSubtitle
            ) {
                actionControl
            }
            if let errorMessage = controller.biometricUnlock.lastErrorMessage {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                    title: "Remote Unlock Notice",
                    subtitle: errorMessage
                )
            }
        }
        KitFooter(
            text: "Optional and off by default. Your Mac login password stays only in this Mac's Keychain, "
                + "never leaves this Mac, requires a fresh iPhone Face ID or Touch ID approval, "
                + "and erases immediately if you turn this off or revoke any paired device."
        )
        .sheet(isPresented: $isShowingSetupSheet) {
            RemoteUnlockSetupSheet(controller: controller)
        }
    }

    private var statusSubtitle: String {
        if controller.biometricUnlock.isReady {
            return "Enabled. Paired iPhones can request a Lock Screen unlock after fresh biometrics."
        }
        if controller.biometricUnlock.isEnabled {
            return "Enabled, but no Mac password is stored in Keychain. Turn off and set up again."
        }
        return "Off. This Mac stores no login password."
    }

    @ViewBuilder
    private var actionControl: some View {
        if controller.biometricUnlock.isEnabled {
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

private struct RemoteUnlockSetupSheet: View {
    let controller: HostSessionController

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    private var canSave: Bool {
        !password.isEmpty && password == confirmPassword && !isSaving
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enable Remote Lock Screen Unlock")
                .font(.headline)

            Text(
                "Enter your macOS login password to store it in this Mac's local Keychain. "
                    + "Vetro never sends your password to your iPhone or iCloud. "
                    + "Turning this off or revoking any paired device deletes the stored password immediately."
            )
            .font(.subheadline)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                SecureField("Mac login password", text: $password)
                    .textFieldStyle(.roundedBorder)
                SecureField("Confirm Mac login password", text: $confirmPassword)
                    .textFieldStyle(.roundedBorder)
            }

            if !confirmPassword.isEmpty, password != confirmPassword {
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
                    clearAndDismiss()
                }
                .buttonStyle(.kit())
                .disabled(isSaving)

                Button("Save to Mac Keychain") {
                    savePassword()
                }
                .buttonStyle(.kit(.prominent))
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func savePassword() {
        let candidate = password
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await controller.enableRemoteUnlock(password: candidate)
                clearAndDismiss()
            } catch {
                errorMessage = "Could not save password to this Mac's Keychain."
                isSaving = false
            }
        }
    }

    private func clearAndDismiss() {
        password = ""
        confirmPassword = ""
        isSaving = false
        dismiss()
    }
}
