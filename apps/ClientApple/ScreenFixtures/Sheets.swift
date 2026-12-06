#if DEBUG
    import SwiftUI

    enum SheetFixture: View {
        case pairMac
        case pairMacManual
        case tailnetSignIn
        case displayFocus
        case inputCheck
        case deviceGroups
        case cloudflareAccess
        case privacyLock
        case failoverBanner

        var body: some View {
            ScreenPlaceholder(title: "Sheets", fixture: "\(self)")
        }
    }
#endif
