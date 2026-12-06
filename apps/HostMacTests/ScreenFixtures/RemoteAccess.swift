import SwiftUI
@testable import VetroHost

enum RemoteAccessFixture: View {
    case signedIn
    case signedOut
    case expiring

    var body: some View {
        switch self {
        case .signedIn: HostSettingsWindowFixture(pane: .remoteAccess)
        case .signedOut, .expiring: HostScreenPlaceholder(title: "Remote Access", fixture: "\(self)")
        }
    }
}
