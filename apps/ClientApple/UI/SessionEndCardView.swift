import SwiftUI

private let palette = KitPalette.standard

struct SessionEndCardView: View {
    nonisolated static let nextTry: LocalizedStringResource = "Vetro tries again when the network changes."

    private static let closeSize: CGFloat = 44

    let store: WorkspaceStore
    let ended: EndedSession
    var isBesideConnect = false

    var body: some View {
        let wake = store.wakeReach(of: ended)
        let sentence = ended.end.title(macName: ended.macName)
        let title = sentence.map { String(localized: $0) } ?? ended.macName
        let nextStep = ended.end.nextStep(wake: wake)
        let steps = [nextStep] + (store.triesAgain(after: ended) ? [Self.nextTry] : [])
        let stepsText = steps.map { String(localized: $0) }.joined(separator: " ")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: ended.end.systemImage, tint: .caution),
                verbatimTitle: title,
                verbatimSubtitle: stepsText
            ) {
                Color.clear.frame(width: Self.closeSize - KitMetrics.rowInset, height: 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: stepsText))
            .accessibilityIdentifier("lobby.sessionEnd")
            .overlay(alignment: .topTrailing) { closeButton }
            if let action = ended.end.action(wake: wake), action != .connect || !isBesideConnect {
                KitActionRow(title: action.title) {
                    Task { await store.run(action, for: ended) }
                }
                .accessibilityIdentifier("lobby.sessionEnd.action")
            }
        }
        .kitSpeaking([sentence].compactMap(\.self) + steps, about: sentence == nil ? ended.macName : nil)
    }

    private var closeButton: some View {
        Button(action: store.dismissCard) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: Self.closeSize, height: Self.closeSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Close"))
        .accessibilityIdentifier("lobby.sessionEnd.close")
        .accessibilityShowsLargeContentViewer {
            Label("Close", systemImage: "xmark")
        }
    }
}
