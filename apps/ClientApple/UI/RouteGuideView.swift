import SwiftUI
import TransportCore

struct RouteGuideView: View {
    let guide: RouteGuide
    var namesRoute = true

    var body: some View {
        HStack(spacing: 7) {
            VStack(spacing: 2) {
                guideRod(KitTone.cobalt.color)
                if guide.dual { guideRod(KitRGB(hex: 0xBFE4FF).color) }
            }
            .accessibilityHidden(true)
            if namesRoute { Text(guide.route.localizedDisplayName) }
            if let expires = guide.expires {
                TimelineView(.explicit([expires])) { _ in
                    if let path = guide.path(at: .now) {
                        Text(path.word).fontWeight(.medium)
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(KitPalette.standard.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func guideRod(_ ink: Color) -> some View {
        Capsule()
            .fill(ink)
            .overlay {
                Capsule().fill(LinearGradient(
                    colors: [.white.opacity(0.62), .clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom
                ))
                Capsule().strokeBorder(KitTone.cobalt.color.opacity(0.65), lineWidth: 0.6)
            }
            .frame(width: 34, height: 4)
    }
}

struct SpokenRoute: ViewModifier {
    let guide: RouteGuide?
    @State private var expired: Date?

    func body(content: Content) -> some View {
        if let guide {
            let route = String(localized: guide.route.localizedDisplayName)
            let path = expired == guide.expires ? nil : guide.path(at: .now).map { String(localized: $0.word) }
            content.accessibilityValue(Text(verbatim: [route, path].compactMap(\.self).joined(separator: ", ")))
                .task(id: guide.expires) {
                    guard let time = guide.expires, time > .now,
                          await (try? Task.sleep(for: .seconds(time.timeIntervalSinceNow))) != nil else { return }
                    expired = time
                }
        } else {
            content
        }
    }
}
