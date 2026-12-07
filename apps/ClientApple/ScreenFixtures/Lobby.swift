#if DEBUG
    import SwiftUI

    enum LobbyFixture: View {
        case populated
        case empty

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
            case .populated: "Vetro"
            case .empty: "No Paired Macs"
            }
        }
    }
#endif
