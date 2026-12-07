#if DEBUG
    import SwiftUI

    enum IPadWorkspaceFixture: View {
        case hardwareKeyboard

        var body: some View {
            KitSheet(title: "iPad Workspace") {} content: {
                KitScrollPage {
                    KitSection {
                        KitRow(title: "iPad Workspace", subtitle: "Placeholder fixture")
                    }
                }
            }
        }
    }
#endif
