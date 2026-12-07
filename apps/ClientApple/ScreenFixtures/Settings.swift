#if DEBUG
    import SwiftUI

    enum SettingsFixture: View {
        case root
        case searchEmpty
        case general
        case keyboardTrackpad
        case security
        case plan
        case diagnostics
        case about

        var body: some View {
            KitSheet(title: title) {} content: {
                KitScrollPage {
                    KitSection {
                        KitRow(title: title, subtitle: "Placeholder fixture")
                    }
                }
            }
        }

        private var title: String {
            switch self {
            case .root: "Settings"
            case .searchEmpty: "Settings Search"
            case .general: "General"
            case .keyboardTrackpad: "Keyboard & Trackpad"
            case .security: "Security"
            case .plan: "Plan"
            case .diagnostics: "Diagnostics"
            case .about: "About"
            }
        }
    }
#endif
