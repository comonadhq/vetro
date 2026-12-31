import SwiftUI

private let palette = KitPalette.standard

struct DesktopAskHeader: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let frontName: String?
    let frontIcon: CGImage?
    let stop: () -> Void

    private var sourceTitle: String {
        switch desktop.phase {
        case .readConsent: "Choose what to read"
        case let .reading(reading): reading.sourceTitle
        default: desktop.filing == nil ? mac.ask.services.assistant.provider.title : "On this Mac"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if desktop.filing != nil {
                Image(systemName: "folder.fill").foregroundStyle(palette.textAction.color).font(.title2)
            } else if let icon = desktop.appIcon ?? frontIcon {
                Image(decorative: icon, scale: 2).resizable().frame(width: 36, height: 36)
            } else {
                Image(systemName: "sparkle.magnifyingglass").font(.title2)
            }
            VStack(alignment: .leading, spacing: 2) {
                DesktopTargetTitle(desktop: desktop, frontName: frontName)
                if mac.ask.isOn {
                    Text(sourceTitle).foregroundStyle(palette.textSecondary.color).font(.caption)
                }
            }
            Spacer()
            if desktop.hasResult, desktop.remaining.isEmpty {
                Button("Close", systemImage: "xmark.circle.fill") { desktop.reset() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(palette.textSecondary.color)
            } else if desktop.isBusy || !desktop.remaining.isEmpty {
                if !mac.ask.services.link.isPending, desktop.replacement == nil, !desktop.talk.isOn {
                    DesktopVoiceControls(mac: mac, desktop: desktop)
                }
                if desktop.canPause, !mac.ask.services.link.isPending {
                    Button("Pause", systemImage: "pause.fill") { desktop.pause(on: mac) }
                        .labelStyle(.iconOnly)
                        .help("Pause and check this window again later")
                        .accessibilityIdentifier("desktopAsk.pause")
                }
                Button("Stop", action: stop)
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("desktopAsk.stop")
            } else {
                if mac.ask.isOn {
                    Label("On this Mac", systemImage: "lock.fill").font(.caption)
                        .foregroundStyle(palette.textSecondary.color)
                }
                Button("Close", systemImage: "xmark.circle.fill") { mac.ask.services.panel.fold() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(palette.textSecondary.color)
            }
        }
    }
}
