import AppKit
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

enum HostPermission: CaseIterable, Identifiable, Sendable {
    case screenRecording
    case accessibility

    var id: Self {
        self
    }

    var function: HostFunction {
        switch self {
        case .screenRecording: .screenRecording
        case .accessibility: .accessibility
        }
    }

    var glyph: KitRowGlyph {
        switch self {
        case .screenRecording: KitRowGlyph(systemImage: "rectangle.dashed.badge.record", tint: .red)
        case .accessibility: KitRowGlyph(systemImage: "accessibility", tint: .blue)
        }
    }

    var connectStep: HostConnectStep {
        switch self {
        case .screenRecording: .openScreenRecording
        case .accessibility: .openAccessibility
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
        case .someApps: "Some Apps"
        case .notAllowed: "Not Allowed"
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

    static let limitsWithNoPermission = "Without Screen Recording, a phone sees no screen. "
        + "Without Accessibility, a phone can only watch. "
        + "Without App Management, Remove App on the phone cannot move other apps to the Trash. "
        + "Without Full Disk Access, Free Up Space skips \(CleanupAccess.ownFolders.skippedKinds.count) "
        + "of \(CleanupGroupKind.allCases.count) groups."

    let controller: HostSessionController

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Privacy & Security")
            KitCard {
                ForEach(HostPermission.allCases) { permission in
                    KitRow(
                        glyph: permission.glyph,
                        title: permission.function.title,
                        subtitle: permission.function.sentence
                    ) {
                        stateAccessory(for: permission)
                    }
                    .home(permission.function)
                }
                appManagementRow
                fullDiskAccessRow
            }
            if let gap = controller.accessibilityGap, controller.accessibilityChecker.asksPerApp {
                KitFooter(text: gap.steps)
            }
            KitFooter(text: Self.limitsWithNoPermission)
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
                Button("Open Privacy & Security") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
            }
        }
        .home(.appManagement)
    }

    private var fullDiskAccessRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "internaldrive", tint: .gray),
            title: HostFunction.fullDiskAccess.title,
            subtitle: HostFunction.fullDiskAccess.sentence
        ) {
            if let url = Self.fullDiskAccessSettingsURL {
                Button("Open Full Disk Access") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.kit())
            }
        }
        .home(.fullDiskAccess)
    }

    private func stateAccessory(for permission: HostPermission) -> some View {
        let isIncomplete = [.notAllowed, .someApps].contains(controller.permissionStatus(permission))
        return HStack(spacing: 10) {
            Text(controller.permissionStateWord(permission))
                .foregroundStyle(isIncomplete ? palette.textDestructive.color : palette.textSecondary.color)
            if isIncomplete {
                Button("Open System Settings") {
                    controller.openSystemSettings(for: permission.connectStep)
                }
                .buttonStyle(.kit())
            }
        }
    }
}
