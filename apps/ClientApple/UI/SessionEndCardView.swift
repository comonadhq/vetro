import SwiftUI

private let palette = KitPalette.standard

struct SessionEndCardView: View {
    nonisolated static let nextTry: LocalizedStringResource = "Vetro tries again when the network changes."

    let store: WorkspaceStore
    let ended: EndedSession
    var isBesideConnect = false

    var body: some View {
        TailnetActionScope(
            store: store,
            retryHost: store.pairedHost(of: ended),
            onOpenSignIn: { store.tailnetSignInSheet = $0 },
            content: { perform in
                KitCard {
                    rows(namesTheMac: true, onTailscale: perform)
                }
            }
        )
    }

    @ViewBuilder
    func rows(namesTheMac: Bool, onTailscale: @escaping (TailnetJoinAction) -> Void) -> some View {
        let card = store.endCard(of: ended)
        let nextTry = store.triesAgain(after: ended) ? Self.nextTry : nil
        let name = card.title.map { String(localized: $0) } ?? ended.macName
        let line = String(localized: card.line)
        let laterLine = nextTry.map { String(localized: $0) }
        let lines = [line, laterLine].compactMap(\.self).joined(separator: " ")
        let startsWithTheLine = card.title == nil && !namesTheMac
        KitRow(
            glyph: KitRowGlyph(systemImage: ended.end.systemImage, tint: .caution),
            verbatimTitle: startsWithTheLine ? line : name,
            verbatimSubtitle: startsWithTheLine ? laterLine : lines
        ) {
            CardCloseButton.space
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: lines))
        .accessibilityIdentifier("lobby.sessionEnd")
        .overlay(alignment: .topTrailing) {
            CardCloseButton(action: store.dismissCard)
                .accessibilityIdentifier("lobby.sessionEnd.close")
        }
        .kitSpeaking(
            [card.title, card.line, nextTry].compactMap(\.self),
            about: card.title == nil ? ended.macName : nil
        )
        if let action = card.action, !isOnThePage(action) {
            KitActionRow(title: action.title) {
                Task { await store.run(action, for: ended, onTailscale: onTailscale) }
            }
            .accessibilityIdentifier("lobby.sessionEnd.action")
        }
    }

    private func isOnThePage(_ action: SessionEndAction) -> Bool {
        guard isBesideConnect else {
            return false
        }
        return switch action {
        case .connect: true
        case .signInToCloudflare: store.pairedHost(of: ended).map { store.macState(of: $0).needsCloudflare } ?? false
        case .wake, .scanCode, .tailscale: false
        }
    }
}

struct CardCloseButton: View {
    private static let side: CGFloat = 44

    static var space: some View {
        Color.clear.frame(width: side - KitMetrics.rowInset, height: 1)
    }

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: Self.side, height: Self.side)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Close"))
        .accessibilityShowsLargeContentViewer {
            Label("Close", systemImage: "xmark")
        }
    }
}
