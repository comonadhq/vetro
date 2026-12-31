import SwiftUI
@testable import VetroHost

enum HostScreen: String, CaseIterable, Sendable {
    case setup
    case remoteAccess = "remote-access"
    case remoteAccessSignedOut = "remote-access-signed-out"
    case remoteAccessExpiring = "remote-access-expiring"
    case remoteAccessCloudflare = "remote-access-cloudflare"
    case pairDevice = "pair-device"
    case pairDeviceManual = "pair-device-manual"
    case pairDeviceGuide = "pair-device-guide"
    case pairDeviceGuideManual = "pair-device-guide-manual"
    case pairDeviceApproval = "pair-device-approval"
    case pairDevicePermission = "pair-device-permission"
    case pairDeviceDone = "pair-device-done"
    case pairDeviceBusy = "pair-device-busy"
    case signInApproval = "sign-in-approval"
    case general
    case devices
    case approvals
    case approvalsWaiting = "approvals-waiting"
    case approvalsAgentOn = "approvals-agent-on"
    case approvalsAgentPaused = "approvals-agent-paused"
    case approvalsAgentUnreadable = "approvals-agent-unreadable"
    case approvalsAgentSheet = "approvals-agent-sheet"
    case approvalsAskSheet = "approvals-ask-sheet"
    case permissions
    case permissionsSomeApps = "permissions-some-apps"
    case permissionsShortcutWarning = "permissions-shortcut-warning"
    case menuBar = "menu-bar"
    case menuBarReady = "menu-bar-ready"
    case menuBarOff = "menu-bar-off"
    case menuBarNoDevice = "menu-bar-no-device"
    case menuBarSharing = "menu-bar-sharing"
    case menuBarShortcutWarning = "menu-bar-shortcut-warning"
    case kitSteps = "kit-steps"
    case kitWays = "kit-ways"
    case kitMoment = "kit-moment"

    @MainActor @ViewBuilder var fixture: some View {
        switch self {
        case .setup: SetupFixture()
        case .remoteAccess: RemoteAccessFixture.signedIn
        case .remoteAccessSignedOut: RemoteAccessFixture.signedOut
        case .remoteAccessExpiring: RemoteAccessFixture.expiring
        case .remoteAccessCloudflare: RemoteAccessFixture.cloudflareSignedIn
        case .pairDevice: PairDeviceFixture.qrCode
        case .pairDeviceManual: PairDeviceFixture.manualDetails
        case .pairDeviceGuide: PairDeviceFixture.guideQRCode
        case .pairDeviceGuideManual: PairDeviceFixture.guideManualDetails
        case .pairDeviceApproval: PairDeviceFixture.approval
        case .pairDevicePermission: PairDeviceFixture.missingPermission
        case .pairDeviceDone: PairDeviceFixture.paired
        case .pairDeviceBusy: PairDeviceFixture.busy
        case .signInApproval: PairDeviceFixture.signInApproval
        case .general: PaneFixture.general
        case .devices: PaneFixture.devices
        case .approvals: PaneFixture.approvals
        case .approvalsWaiting: PaneFixture.approvalsWaiting
        case .approvalsAgentOn: PaneFixture.approvalsAgentOn
        case .approvalsAgentPaused: PaneFixture.approvalsAgentPaused
        case .approvalsAgentUnreadable: PaneFixture.approvalsAgentUnreadable
        case .approvalsAgentSheet: AgentHookSheetFixture()
        case .approvalsAskSheet: AskConsentSheet(controller: makeRemoteSetupHost(hostTailnet: nil))
        case .permissions: PaneFixture.permissions
        case .permissionsSomeApps: PaneFixture.permissionsSomeApps
        case .permissionsShortcutWarning: PaneFixture.permissionsShortcutWarning
        case .menuBar: MenuBarFixture.idle
        case .menuBarReady: MenuBarFixture.ready
        case .menuBarOff: MenuBarFixture.off
        case .menuBarNoDevice: MenuBarFixture.noDevice
        case .menuBarSharing: MenuBarFixture.sharing
        case .menuBarShortcutWarning: MenuBarFixture.shortcutWarning
        case .kitSteps: KitPartsGallery.steps.frame(width: 480)
        case .kitWays: KitPartsGallery.ways.frame(width: 480)
        case .kitMoment:
            KitPartsGallery.moment
                .frame(width: 480, height: 300)
                .environment(\.vetroOptics, VetroOpticalPolicy(reduceMotion: true))
        }
    }
}

private struct SetupFixture: View {
    @State private var host = makeRemoteSetupHost(hostTailnet: nil)
    @State private var route = HostSettingsRoute.remoteAccess

    var body: some View {
        HostSettingsView(controller: host, lifecycleStore: makeTestLifecycleStore(), route: $route)
            .frame(width: 880, height: 680)
    }
}

extension HostSessionController {
    func listeningForScreens() -> HostSessionController {
        isHosting = true
        listeningPort = 47800
        return self
    }

    func sharingForScreens() -> HostSessionController {
        sharing.wish = .on
        sharing.devices = .loaded(count: 1)
        return self
    }
}
