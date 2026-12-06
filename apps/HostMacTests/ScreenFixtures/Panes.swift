import SwiftUI
@testable import VetroHost

enum PaneFixture: View {
    case general
    case devices
    case permissions

    var body: some View {
        switch self {
        case .general: HostSettingsWindowFixture(pane: .general)
        case .devices: HostSettingsWindowFixture(pane: .devices)
        case .permissions: HostSettingsWindowFixture(pane: .permissions)
        }
    }
}
