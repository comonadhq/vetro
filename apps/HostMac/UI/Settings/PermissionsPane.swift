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
        case .accessibility: "Sends your taps and keys to this Mac."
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
            }
            KitFooter(
                text: "Without Screen Recording, a Client sees no screen. "
                    + "Without Accessibility, each Session is View-Only."
            )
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
