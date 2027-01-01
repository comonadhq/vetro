import SwiftUI

struct MacCarePage: View {
    let actions: [VetroAction]
    let facts: FunctionFacts
    let onBack: () -> Void
    let onClose: () -> Void
    let run: (VetroAction) -> Void

    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                KitBarButton(kind: .back, action: onBack)
                Text("Care")
                    .kitBarTitle()
                    .accessibilityFocused($isTitleFocused)
                KitBarButton(kind: .close, action: onClose)
            }
            .pageRow()
            KitCard {
                ForEach(actions) { action in
                    FunctionRow(action.function, block: action.function.block(facts)) { run(action) }
                        .pageRow()
                }
            }
        }
        .onAppear { isTitleFocused = true }
    }
}
