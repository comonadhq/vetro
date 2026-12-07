#if DEBUG
    import SwiftUI

    enum TailnetFixture: View {
        case page
        case joinCard
        case upgrade
        case connectionCheck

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
            case .page: "Tailscale"
            case .joinCard: "Join Tailscale"
            case .upgrade: "Vetro Personal"
            case .connectionCheck: "Connection Check"
            }
        }
    }
#endif
