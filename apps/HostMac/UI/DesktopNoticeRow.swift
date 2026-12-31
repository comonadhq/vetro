import SwiftUI

private let palette = KitPalette.standard

struct DesktopNoticeRow: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let notice: DesktopTalk.Notice

    var body: some View {
        let line = notice.line(mac.ask.services.preferences.speech.files)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: notice.symbol)
                    .foregroundStyle(palette.textSecondary.color)
                    .accessibilityHidden(true)
                Text(verbatim: line.text)
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("desktopAsk.notice")
            }
            if line.percent != nil || !line.ways.isEmpty {
                HStack(spacing: 10) {
                    if let percent = line.percent {
                        ProgressView(value: Double(percent), total: 100)
                            .frame(maxWidth: 220)
                            .accessibilityLabel("Download")
                        Text("\(percent)%").font(.callout).monospacedDigit()
                            .foregroundStyle(palette.textSecondary.color)
                    }
                    ForEach(line.ways, id: \.title) { way in
                        Button(way.title) { Task { await desktop.take(way, on: mac) } }
                            .buttonStyle(.kit(line.percent == nil && way == line.ways.first ? .prominent : .standard))
                            .accessibilityIdentifier("desktopAsk.way")
                    }
                }
            }
        }
        .onChange(of: line.text, initial: true) { AccessibilityNotification.Announcement(line.text).post() }
    }
}
