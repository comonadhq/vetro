import SwiftUI
@testable import VetroHost

enum HostScreen: String, CaseIterable, Sendable {
    case remoteAccess = "remote-access"
    case remoteAccessSignedOut = "remote-access-signed-out"
    case remoteAccessExpiring = "remote-access-expiring"
    case pairDevice = "pair-device"
    case pairDeviceManual = "pair-device-manual"
    case signInApproval = "sign-in-approval"
    case general
    case devices
    case permissions
    case menuBar = "menu-bar"
    case menuBarSharing = "menu-bar-sharing"

    @MainActor @ViewBuilder var fixture: some View {
        switch self {
        case .remoteAccess: RemoteAccessFixture.signedIn
        case .remoteAccessSignedOut: RemoteAccessFixture.signedOut
        case .remoteAccessExpiring: RemoteAccessFixture.expiring
        case .pairDevice: PairDeviceFixture.qrCode
        case .pairDeviceManual: PairDeviceFixture.manualDetails
        case .signInApproval: PairDeviceFixture.signInApproval
        case .general: PaneFixture.general
        case .devices: PaneFixture.devices
        case .permissions: PaneFixture.permissions
        case .menuBar: MenuBarFixture.idle
        case .menuBarSharing: MenuBarFixture.sharing
        }
    }
}

struct HostScreenPlaceholder: View {
    let title: String
    let fixture: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title2.bold())
            Text("Fixture: \(fixture)")
            Text("This screen has no fixture yet.")
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 480, height: 320, alignment: .topLeading)
    }
}

struct HostSettingsWindowFixture: View {
    let pane: HostSettingsPane
    @State private var controller = makeRemoteSetupHost(hostTailnet: nil)
    @State private var lifecycleStore = HostAppBootstrap.makeInitialLifecycleStore()

    var body: some View {
        HostSettingsView(controller: controller, lifecycleStore: lifecycleStore, selection: .constant(pane))
            .frame(width: 880, height: 680)
    }
}
