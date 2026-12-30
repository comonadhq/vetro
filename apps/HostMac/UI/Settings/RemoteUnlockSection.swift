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

    static func statusPresentation(
        for state: HostBiometricUnlockState,
        permission: HostPermissionStatus = .allowed
    ) -> RemoteUnlockStatusPresentation {
        if state.hasPendingErase {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "exclamationmark.triangle.fill",
                isWarning: true,
                subtitle: "Off, but the saved password is still in the Keychain. Vetro tries again to delete it.",
                noticeMessage: state.lastErrorMessage ?? HostKeychainProblem.passwordLeft.message,
                showsRetryEraseAction: true
            )
        }
        if state.isEnabled, permission == .someApps {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "exclamationmark.triangle.fill",
                isWarning: true,
                subtitle: "On, but it cannot work, because Vetro can control only some apps. "
                    + "Follow the steps above to allow control of all apps.",
                noticeMessage: state.lastErrorMessage,
                showsRetryEraseAction: false
            )
        }
        if state.isReady {
            let subtitle = state.isPromptFillEnabled
                ? "On. Face ID or Touch ID unlocks this Mac and fills Mac password prompts."
                : "On. A paired iPhone unlocks this Mac after Face ID or Touch ID."
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "lock.open.fill",
                isWarning: false,
                subtitle: subtitle,
                noticeMessage: state.lastErrorMessage,
                showsRetryEraseAction: false
            )
        }
        if state.isEnabled {
            return RemoteUnlockStatusPresentation(
                glyphSystemImage: "lock.fill",
                isWarning: false,
                subtitle: "On, but this Mac has no saved password. Turn it off, then set it up again.",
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
        let presentation = Self.statusPresentation(
            for: controller.biometricUnlock,
            permission: controller.accessibilityPermission
        )
        KitSectionHeader(title: "Lock Screen and Passwords")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: presentation.glyphSystemImage,
                    tint: presentation.isWarning ? .caution : (controller.biometricUnlock.isReady ? .green : .gray)
                ),
                title: HostFunction.unlockWithIPhone.title,
                subtitle: presentation.subtitle
            ) {
                actionControl(presentation: presentation)
            }
            .home(.unlockWithIPhone)
            if controller.biometricUnlock.isReady {
                KitRow(
                    glyph: KitRowGlyph(
                        systemImage: "key.fill",
                        tint: controller.biometricUnlock.isPromptFillEnabled ? .green : .gray
                    ),
                    title: "Fill Mac Password Prompts",
                    subtitle: "Let Face ID or Touch ID on your iPhone or iPad fill macOS admin and password prompts. "
                        + "Turning this off deletes the saved password."
                ) {
                    Toggle("Fill Mac Password Prompts", isOn: promptFillBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(isWorking)
                }
            }
            if let noticeMessage = presentation.noticeMessage {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "Check the Keychain",
                    subtitle: noticeMessage
                )
            }
        }
        KitFooter(
            text: HostFunction.unlockWithIPhone.sentence
                + " Your login password stays in the Keychain of this Mac and never leaves this Mac."
                + " When you turn this off or revoke a device, Vetro deletes the password."
        )
        .sheet(isPresented: $isShowingSetupSheet) {
            RemoteUnlockSetupSheet(controller: controller)
                .presentationPreventsAppTermination(false)
        }
    }

    private var promptFillBinding: Binding<Bool> {
        Binding(
            get: { controller.biometricUnlock.isPromptFillEnabled },
            set: { enabled in
                isWorking = true
                Task {
                    _ = await controller.setPromptFillEnabled(enabled)
                    isWorking = false
                }
            }
        )
    }

    @ViewBuilder
    private func actionControl(presentation: RemoteUnlockStatusPresentation) -> some View {
        if presentation.showsRetryEraseAction {
            Button("Delete Password") {
                isWorking = true
                Task {
                    _ = await controller.retryPendingUnlockPasswordErase()
                    isWorking = false
                }
            }
            .buttonStyle(.kit(.destructive))
            .disabled(isWorking)
        } else if controller.biometricUnlock.isEnabled {
            Button("Turn Off and Delete Password") {
                isWorking = true
                Task {
                    _ = await controller.disableRemoteUnlock()
                    isWorking = false
                }
            }
            .buttonStyle(.kit(.destructive))
            .disabled(isWorking)
        } else {
            Button("Turn On…") {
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
    var enablePromptFill = true

    var isComplete: Bool {
        !password.isEmpty && password == confirmation
    }

    func clear() {
        password = ""
        confirmation = ""
        enablePromptFill = true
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
            Text(HostFunction.unlockWithIPhone.title)
                .font(.headline)

            Text(
                "Enter the password that you use to sign in to this Mac. "
                    + "It stays in the Keychain of this Mac. Vetro never sends it to your iPhone, iPad, or iCloud. "
                    + "When you turn this off or revoke a device, Vetro deletes the password."
            )
            .font(.subheadline)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                SecureField("Login Password", text: $draft.password)
                    .textFieldStyle(.roundedBorder)
                SecureField("Login Password Again", text: $draft.confirmation)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle("Also fill Mac password prompts with Face ID or Touch ID", isOn: $draft.enablePromptFill)
                .font(.subheadline)

            if !draft.confirmation.isEmpty, draft.password != draft.confirmation {
                Text("The two passwords are not the same. Type them again.")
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

                Button("Save Password") {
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
        let enablePromptFill = draft.enablePromptFill
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await controller.enableRemoteUnlock(password: candidate, enablePromptFill: enablePromptFill)
                dismiss()
            } catch {
                errorMessage = HostKeychainProblem.savedPassword.message
                isSaving = false
            }
        }
    }
}
