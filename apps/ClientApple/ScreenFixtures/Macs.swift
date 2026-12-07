#if DEBUG
    import SwiftUI

    enum MacsFixture: View {
        case list
        case details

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
            case .list: "Macs"
            case .details: "Mac Details"
            }
        }
    }
#endif
