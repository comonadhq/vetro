import SwiftUI

struct PlanWaitCard: View {
    let store: WorkspaceStore

    var body: some View {
        if store.isWaitingForPlan {
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: "hourglass", tint: .gray), title: PlanWait.text)
            }
            .accessibilityIdentifier("lobby.planWait")
        }
    }
}
