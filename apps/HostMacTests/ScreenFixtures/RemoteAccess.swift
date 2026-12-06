import SwiftUI

enum RemoteAccessFixture: View {
    case signedIn
    case signedOut
    case expiring

    var body: some View {
        HostScreenPlaceholder(title: "Remote Access", fixture: "\(self)")
    }
}
