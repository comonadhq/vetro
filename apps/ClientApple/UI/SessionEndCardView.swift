import SwiftUI

struct SessionEndCardView: View {
    let store: WorkspaceStore
    let ended: EndedSession

    var body: some View {
        let wake = store.wakeReach(of: ended)
        let sentence = ended.end.title(macName: ended.macName)
        let title = sentence.map { String(localized: $0) } ?? ended.macName
        let nextStep = ended.end.nextStep(wake: wake)
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: ended.end.systemImage, tint: .orange),
                verbatimTitle: title,
                subtitle: nextStep
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(nextStep))
            .accessibilityIdentifier("lobby.sessionEnd")
            if let action = ended.end.action(wake: wake) {
                KitActionRow(title: action.title) {
                    Task { await store.run(action, for: ended) }
                }
                .accessibilityIdentifier("lobby.sessionEnd.action")
            }
        }
        .kitSpeaking([sentence, nextStep].compactMap(\.self), about: sentence == nil ? ended.macName : nil)
    }
}
