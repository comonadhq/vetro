import SwiftUI
import TransportCore

struct RouteGuideView: View {
    let guide: RouteGuide

    var body: some View {
        Label {
            Text(guide.route.localizedDisplayName)
        } icon: {
            Image(systemName: MacWay(guide.route).systemImage)
        }
        .labelStyle(.titleAndIcon)
        .font(.subheadline)
        .foregroundStyle(KitPalette.standard.textSecondary.color)
    }
}

struct RoutePathWord: View {
    let guide: RouteGuide

    var body: some View {
        if let expires = guide.expires {
            TimelineView(.explicit([expires])) { _ in
                if let path = guide.path(at: .now) {
                    Text(verbatim: "\(String(localized: path.word)) ·")
                }
            }
        }
    }
}

struct SpokenRoute: ViewModifier {
    let guide: RouteGuide?

    func body(content: Content) -> some View {
        if let guide {
            content.accessibilityValue(Text(guide.route.localizedDisplayName))
        } else {
            content
        }
    }
}
