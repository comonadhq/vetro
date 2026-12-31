import SwiftUI

private let palette = KitPalette.standard

struct DesktopNoticeRow: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let notice: DesktopTalk.Notice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(notice.text, systemImage: notice.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("desktopAsk.notice")
            ForEach(notice.ways, id: \.title) { way in
                Button(way.title) { Task { await desktop.take(way, on: mac) } }
                    .buttonStyle(.kit(way == notice.ways.first ? .prominent : .standard))
                    .accessibilityIdentifier("desktopAsk.way")
            }
        }
    }
}
