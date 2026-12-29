import SwiftUI

struct ReconnectionCardView: View {
    let store: WorkspaceStore
    var isPageHeader = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let status = store.failoverStatus
        if isPageHeader {
            if status.isWaitingForNetwork {
                waitingHeader
            } else {
                pageHeader
            }
        } else {
            KitCard {
                progress
                cancel
            }
            .kitSpeaking(status.isReconnecting ? [] : [status.titleText, status.detailText])
        }
    }

    var progress: some View {
        status {
            KitRow(glyph: glyph, title: heading, verbatimSubtitle: detail) {
                if store.failoverStatus.isReconnecting { ProgressView() }
            }
        }
    }

    private var waitingHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lobby.reconnection")
            pageCancel
            Text(verbatim: detail)
                .foregroundStyle(.secondary)
        }
        .kitSpeaking([heading, store.failoverStatus.detailText])
    }

    private var pageHeader: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            status {
                HStack(spacing: 16) {
                    if !size.isAccessibilitySize { glyph.tile(size: 56) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(heading).font(size.isAccessibilitySize ? .headline : .title.bold())
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(verbatim: detail).foregroundStyle(.secondary)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            pageCancel
        }
    }

    private var pageCancel: some View {
        cancel
            .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
            .glassEffect(.regular.interactive(), in: .capsule)
            .pillHighlight()
    }

    private func status(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(store.failoverStatus.titleText))
            .accessibilityValue(Text(store.failoverStatus.detailText))
            .accessibilityIdentifier("lobby.reconnection")
    }

    var cancel: some View {
        KitActionRow(title: "Cancel", role: .destructive) { store.stopReconnecting() }
            .accessibilityIdentifier("lobby.reconnection.cancel")
    }

    private var heading: LocalizedStringResource {
        guard case let .reconnecting(name, _, _, _) = store.failoverStatus else {
            return store.failoverStatus.titleText
        }
        return "Reconnecting to \(name)"
    }

    private var detail: String {
        let status = store.failoverStatus
        let text = String(localized: status.detailText)
        guard case let .reconnecting(_, route?, _, _) = status else { return text }
        return "\(String(localized: route.localizedDisplayName)) · \(text)"
    }

    private var glyph: KitRowGlyph {
        guard store.failoverStatus.isReconnecting else {
            return KitRowGlyph(systemImage: "wifi.slash", tint: .caution)
        }
        if let host = store.failoverTargetHost { return store.macGlyph(for: host) }
        return KitRowGlyph(systemImage: "display", tint: .blue)
    }
}
