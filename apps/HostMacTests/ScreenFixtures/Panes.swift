import SwiftUI

enum PaneFixture: View {
    case general
    case devices
    case permissions

    var body: some View {
        HostScreenPlaceholder(title: "Settings", fixture: "\(self)")
    }
}
