import AppKit
import SwiftUI

private let palette = KitPalette.standard

enum HostPermission: CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .screenRecording: "Screen Recording"
        case .accessibility: "Accessibility"
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: "Shows this Mac on your iPhone or iPad."
        case .accessibility: "Sends your taps and keys to this Mac, and finds the menu commands that you search."
        }
    }

    var glyph: KitRowGlyph {
        switch self {
        case .screenRecording: KitRowGlyph(systemImage: "rectangle.dashed.badge.record", tint: .red)
        case .accessibility: KitRowGlyph(systemImage: "accessibility", tint: .blue)
        }
    }

    var settingsURL: URL? {
        switch self {
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }
}

extension HostSessionController {
    func permissionStatus(_ permission: HostPermission) -> HostPermissionStatus {
        switch permission {
        case .screenRecording: screenRecordingPermission
        case .accessibility: accessibilityPermission
        }
    }

    func permissionStateWord(_ permission: HostPermission) -> String {
        switch permissionStatus(permission) {
        case .unchecked: "Not Checked"
        case .allowed: "Allowed"
        case .notAllowed: "Not Allowed"
        }
    }
}

struct PermissionsPane: View {
    static let appManagementSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
    )

    let controller: HostSessionController

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Privacy & Security")
            KitCard {
                ForEach(HostPermission.allCases) { permission in
                    KitRow(glyph: permission.glyph, title: permission.title, subtitle: permission.purpose) {
                        stateAccessory(for: permission)
                    }
                }
                appManagementRow
            }
            KitFooter(
                text: "Without Screen Recording, a Client sees no screen. "
                    + "Without Accessibility, each Session is View-Only. "
                    + "Without App Management, Remove App cannot move other app bundles to the Trash."
            )
            RemoteUnlockSection(controller: controller)
            gestureShortcutsSection
            HStack {
                Spacer()
                Button("Recheck") {
                    Task { await controller.recheckPermissions() }
                }
                .buttonStyle(.kit())
            }
        }
        .task {
            await controller.recheckPermissions()
        }
    }

    @ViewBuilder
    private var gestureShortcutsSection: some View {
        KitSectionHeader(title: "Mac Gesture Shortcuts")
        KitCard {
            switch controller.gestureShortcutCheckResult {
            case .unchecked:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "command.square", tint: .gray),
                    title: "Gesture Shortcuts",
                    subtitle: "Not checked yet."
                ) {
                    Text("Not Checked")
                        .foregroundStyle(palette.textSecondary.color)
                }
            case .allMatching:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green),
                    title: "Gesture Shortcuts",
                    subtitle: "Mission Control, Spaces, App Exposé, and Show Desktop match what Vetro sends."
                ) {
                    Text("Matching")
                        .foregroundStyle(palette.textSecondary.color)
                }
            case let .warnings(warnings):
                if controller.isGestureShortcutWarningDismissed {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        title: "Gesture Shortcut Warning Dismissed",
                        subtitle: "\(warnings.count) shortcut\(warnings.count == 1 ? "" : "s") off or remapped."
                    ) {
                        Button("Show Warning") {
                            controller.reopenGestureShortcutWarning()
                        }
                        .buttonStyle(.kit())
                    }
                } else {
                    ForEach(warnings) { warning in
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                            title: warning.gestureName,
                            subtitle: warning.detailMessage
                        ) {
                            Text(warning.expectedShortcut.displayDescription)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(palette.textSecondary.color)
                        }
                    }
                    shortcutWarningActionRow(showKeyboardSettings: true)
                }
            case let .failed(message):
                if controller.isGestureShortcutWarningDismissed {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        title: "Shortcut Check Warning Dismissed",
                        subtitle: "Vetro could not verify macOS gesture shortcuts."
                    ) {
                        Button("Show Warning") {
                            controller.reopenGestureShortcutWarning()
                        }
                        .buttonStyle(.kit())
                    }
                } else {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        title: "Shortcut Check Failed",
                        subtitle: message
                    )
                    shortcutWarningActionRow(showKeyboardSettings: false)
                }
            }
        }
        KitFooter(
            text: "Three- and four-finger swipes post the default macOS shortcuts. "
                + "Vetro never changes your macOS shortcut settings."
        )
    }

    private func shortcutWarningActionRow(showKeyboardSettings: Bool) -> some View {
        HStack(spacing: 8) {
            if showKeyboardSettings, let url = HostSessionController.keyboardShortcutsSettingsURL {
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
            glyph: KitRowGlyph(systemImage: "app.badge.checkmark", tint: .orange),
            title: "App Management",
            subtitle: "Optional. Needed only to move an app bundle to the Trash remotely."
        ) {
            if let url = Self.appManagementSettingsURL {
                Button("Open Privacy & Security") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
            }
        }
    }

    private func stateAccessory(for permission: HostPermission) -> some View {
        let isNotAllowed = controller.permissionStatus(permission) == .notAllowed
        return HStack(spacing: 10) {
            Text(controller.permissionStateWord(permission))
                .foregroundStyle(isNotAllowed ? palette.textDestructive.color : palette.textSecondary.color)
            if isNotAllowed, let url = permission.settingsURL {
                Button("Open System Settings") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
            }
        }
    }
}
