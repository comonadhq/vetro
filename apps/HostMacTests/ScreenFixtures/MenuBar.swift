import SwiftUI

enum MenuBarFixture: View {
    case idle
    case sharing

    var body: some View {
        HostScreenPlaceholder(title: "Menu Bar", fixture: "\(self)")
    }
}
