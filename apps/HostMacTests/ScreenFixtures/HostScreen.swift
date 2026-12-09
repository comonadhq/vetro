import SwiftUI
@testable import VetroHost

enum HostScreen: String, CaseIterable, Sendable {
    case remoteAccess = "remote-access"
    case remoteAccessSignedOut = "remote-access-signed-out"
    case remoteAccessExpiring = "remote-access-expiring"
    case remoteAccessCloudflare = "remote-access-cloudflare"
    case pairDevice = "pair-device"
    case pairDeviceManual = "pair-device-manual"
    case signInApproval = "sign-in-approval"
    case general
    case devices
    case permissions
    case permissionsShortcutWarning = "permissions-shortcut-warning"
    case menuBar = "menu-bar"
    case menuBarSharing = "menu-bar-sharing"
    case menuBarShortcutWarning = "menu-bar-shortcut-warning"

    @MainActor @ViewBuilder var fixture: some View {
        switch self {
        case .remoteAccess: RemoteAccessFixture.signedIn
        case .remoteAccessSignedOut: RemoteAccessFixture.signedOut
        case .remoteAccessExpiring: RemoteAccessFixture.expiring
        case .remoteAccessCloudflare: RemoteAccessFixture.cloudflareSignedIn
        case .pairDevice: PairDeviceFixture.qrCode
        case .pairDeviceManual: PairDeviceFixture.manualDetails
        case .signInApproval: PairDeviceFixture.signInApproval
        case .general: PaneFixture.general
        case .devices: PaneFixture.devices
        case .permissions: PaneFixture.permissions
        case .permissionsShortcutWarning: PaneFixture.permissionsShortcutWarning
        case .menuBar: MenuBarFixture.idle
        case .menuBarSharing: MenuBarFixture.sharing
        case .menuBarShortcutWarning: MenuBarFixture.shortcutWarning
        }
    }
}
