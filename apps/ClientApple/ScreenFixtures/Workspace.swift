#if DEBUG
    import SwiftUI

    enum WorkspaceFixture: View {
        case trackpad
        case keyboard
        case functionKeys
        case tabletop
        case surfaceNotice

        var body: some View {
            ScreenPlaceholder(title: "Workspace", fixture: "\(self)")
        }
    }
#endif
