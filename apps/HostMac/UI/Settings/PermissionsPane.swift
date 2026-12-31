import AppKit
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

extension HostPermission {
    var function: HostFunction {
        switch self {
        case .screenRecording: .screenRecording
        case .accessibility: .accessibility
        case .localNetwork: .localNetwork
        }
    }

    var glyph: KitRowGlyph {
        switch self {
        case .screenRecording: KitRowGlyph(systemImage: "rectangle.dashed.badge.record", tint: .indigo)
        case .accessibility: KitRowGlyph(systemImage: "accessibility", tint: .blue)
        case .localNetwork: KitRowGlyph(systemImage: "wifi", tint: .blue)
        }
    }
}

extension HostSessionController {
    func permissionLine(_ permission: HostPermission) -> String {
        let status = permissionStatus(permission)
        guard [.notAllowed, .someApps].contains(status) else {
            return permission.function.sentence
        }
        return switch permission {
        case .screenRecording: "A phone sees no screen. \(missingPermission?.detail ?? "")"
        case .accessibility: accessibilityGap.map { "\($0.limit) \($0.steps)" } ?? permission.function.sentence
        case .localNetwork: "A phone cannot find this Mac on your Wi-Fi. Switch on Vetro for Mac in the list."
        }
    }
}

struct PermissionsPane: View {
    static let appManagementSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
    )
    static let fullDiskAccessSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
    )

    static let diskAccessLine = "\(HostFunction.fullDiskAccess.sentence) Without it, Free Up Space skips "
        + "\(CleanupAccess.ownFolders.skippedKinds.count) of \(CleanupGroupKind.allCases.count) groups."

    let controller: HostSessionController

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Privacy & Security")
            KitCard {
                ForEach(HostPermission.allCases) { permission in
                    KitRow(
                        glyph: permission.glyph,
                        title: permission.function.title,
                        subtitle: controller.permissionLine(permission)
                    ) {
                        stateAccessory(for: permission)
                    }
                    .home(permission.function)
                }
                MicrophoneAccessRow(mac: controller)
            }
            KitSectionHeader(title: "Optional")
            KitCard {
                appManagementRow
                fullDiskAccessRow
            }
            gestureShortcutsSection
        }
        .watchesPermissions(of: controller)
    }

    @ViewBuilder
    private var gestureShortcutsSection: some View {
        KitSectionHeader(title: HostFunction.gestureShortcuts.title)
        KitCard {
            switch controller.gestureShortcutCheckResult {
            case .unchecked:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "command.square", tint: .gray),
                    title: HostFunction.gestureShortcuts.title,
                    subtitle: HostFunction.gestureShortcuts.sentence
                ) {
                    Text("Not Checked")
                        .foregroundStyle(palette.textSecondary.color)
                }
            case .allMatching:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green),
                    title: HostFunction.gestureShortcuts.title,
                    subtitle: "Mission Control, Spaces, App Exposé and Show Desktop match your finger swipes."
                ) {
                    Text("Matching")
                        .foregroundStyle(palette.textSecondary.color)
                }
            case let .warnings(warnings):
                if controller.isGestureShortcutWarningDismissed {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                        title: "Some Shortcuts Do Not Match",
                        subtitle: warnings.count == 1
                            ? "1 Mac shortcut is off or changed."
                            : "\(warnings.count) Mac shortcuts are off or changed."
                    ) {
                        Button("Show") {
                            controller.reopenGestureShortcutWarning()
                        }
                        .buttonStyle(.kit())
                    }
                } else {
                    ForEach(warnings) { warning in
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                            title: warning.gestureName,
                            subtitle: warning.detailMessage
                        ) {
                            Text(warning.expectedShortcut.displayDescription)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(palette.textSecondary.color)
                        }
                    }
                    shortcutActionRow
                }
            case let .failed(message):
                if controller.isGestureShortcutWarningDismissed {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                        title: "Shortcuts Not Checked",
                        subtitle: "Vetro could not read the shortcuts of this Mac."
                    ) {
                        Button("Show") {
                            controller.reopenGestureShortcutWarning()
                        }
                        .buttonStyle(.kit())
                    }
                } else {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                        title: "Shortcuts Not Checked",
                        subtitle: message
                    )
                    shortcutActionRow
                }
            }
        }
        .home(.gestureShortcuts)
        KitFooter(
            text: "Swipes with three and four fingers on the phone use the standard shortcuts of the Mac. "
                + "Vetro never changes them."
        )
    }

    private var shortcutActionRow: some View {
        HStack(spacing: 8) {
            if let url = HostSessionController.keyboardShortcutsSettingsURL {
                Button("Open Keyboard Shortcuts") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
            }
            Spacer()
            Button("Dismiss") {
                controller.dismissGestureShortcutWarning()
            }
            .buttonStyle(.kit())
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
    }

    private var appManagementRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "app.badge.checkmark", tint: .blue),
            title: HostFunction.appManagement.title,
            subtitle: HostFunction.appManagement.sentence
        ) {
            if let url = Self.appManagementSettingsURL {
                Button("Open Settings") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
                .accessibilityLabel("Open Settings for App Management")
            }
        }
        .home(.appManagement)
    }

    private var fullDiskAccessRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "internaldrive", tint: .gray),
            title: HostFunction.fullDiskAccess.title,
            subtitle: Self.diskAccessLine
        ) {
            if let url = Self.fullDiskAccessSettingsURL {
                Button("Open Settings") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
                .accessibilityLabel("Open Settings for Full Disk Access")
            }
        }
        .home(.fullDiskAccess)
    }

    private func stateAccessory(for permission: HostPermission) -> some View {
        let isIncomplete = [.notAllowed, .someApps].contains(controller.permissionStatus(permission))
        let isScreen = permission == .screenRecording
        let isChecking = isScreen && controller.sharing.screenCheck == .running
        let hasFailed = controller.sharing.screen == .refused && controller.sharing.screenCheck == .failed
        let saysCheck = isScreen && (isChecking || hasFailed || !isIncomplete)
        return HStack(spacing: 10) {
            Text(saysCheck ? controller.screenCheckLine : controller.permissionStateWord(permission))
                .foregroundStyle(
                    isIncomplete && !isChecking
                        ? palette.textDestructive.color
                        : palette.textSecondary.color
                )
            if isIncomplete || isScreen {
                Button(controller.permissionStep(permission).title) {
                    controller.openSystemSettings(for: permission)
                }
                .buttonStyle(.kit())
                .disabled(isChecking)
            }
        }
    }
}
