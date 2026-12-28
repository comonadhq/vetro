import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct OpenAppsSection: View {
    let store: WorkspaceStore

    private static let refreshPause = Duration.seconds(5)

    var body: some View {
        let page = store.openAppsPage
        KitSection(header: "Open Apps", footer: page == .list ? listFooter : nil) {
            switch page {
            case .olderMac:
                OlderMacRow()
            case let .blocked(block):
                KitRow(
                    glyph: KitRowGlyph(systemImage: block.systemImage, tint: .caution),
                    title: block.reason,
                    subtitle: block.nextStep
                )
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 52)
            case let .refused(status):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: CleanupCopy.problem(.refused(status))
                )
            case .list:
                ForEach(store.openApps.rows) { row in
                    OpenAppRow(row: row, artwork: store.artwork(name: row.app.name, bundle: row.app.bundleID)) {
                        Task { await store.quitOpenApp(row.id) }
                    }
                }
            }
        }
        .task(id: page.asksTheMac) {
            while !Task.isCancelled, store.openAppsPage.asksTheMac {
                await store.requestOpenApps()
                try? await Task.sleep(for: Self.refreshPause)
            }
        }
    }

    private var listFooter: LocalizedStringResource {
        """
        Quit asks an app to close. The app can ask you to save on the Mac screen. \
        An app can use more memory than this list shows.
        """
    }
}

private extension FunctionBlock {
    var systemImage: String {
        if case let .macRefuses(reason, _) = self { reason.systemImage } else { "hand.raised.fill" }
    }
}

private struct OpenAppRow: View {
    let row: ClientOpenAppsState.Row
    let artwork: MacAppArtwork
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    let quit: () -> Void

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 60
    @ScaledMetric(relativeTo: .subheadline) private var buttonHeight: CGFloat = 34
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = kitRowLayout(for: dynamicTypeSize)
        let size = min(tileSize, KitMetrics.largestTile)
        let inset = size + KitMetrics.tileGap
        layout {
            HStack(spacing: KitMetrics.tileGap) {
                MacAppTile(artwork: artwork, size: size)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.app.name)
                        .foregroundStyle(palette.textPrimary.color)
                    if let detail {
                        detail
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            trailing
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? inset : 0)
        }
        .containerValue(\.kitDividerLeading, KitMetrics.rowInset + inset)
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .onChange(of: row.state) { _, state in
            announce(state)
        }
    }

    private var detail: Text? {
        switch row.state {
        case .open, .closing: Text(verbatim: ResourceSheetFormatter.formatBytes(row.app.memoryBytes))
        case .closed: nil
        case .stillOpen: Text("Still open. The app can have a question on the Mac screen.")
        case .noAnswer: Text("The Mac gave no answer.")
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch row.state {
        case .closing:
            ProgressView()
                .frame(minWidth: 44, minHeight: 44)
        case .closed:
            Text("Closed")
                .foregroundStyle(palette.textSecondary.color)
        case .open, .stillOpen, .noAnswer:
            if row.app.canQuit {
                Button(action: quit) {
                    Text("Quit")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .padding(.horizontal, 14)
                        .frame(minHeight: buttonHeight)
                        .background(palette.badge.color, in: .capsule)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Quit \(row.app.name)"))
            }
        }
    }

    private func announce(_ state: ClientOpenAppsState.RowState) {
        let result: String? = switch state {
        case .open, .closing: nil
        case .closed: String(localized: "Closed")
        case .stillOpen: String(localized: "Still open. The app can have a question on the Mac screen.")
        case .noAnswer: String(localized: "The Mac gave no answer.")
        }
        if let result {
            AccessibilityNotification.Announcement("\(row.app.name), \(result)").post()
        }
    }
}
