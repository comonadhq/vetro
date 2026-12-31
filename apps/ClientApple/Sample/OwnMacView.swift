import SwiftUI

struct OwnMacView: View {
    private static let functions: [VetroFunction] = [
        .commands, .arrangeWindows, .vetroDisplay, .macSound, .clipboardSync, .sendFile, .gamepad, .freeUpSpace,
        .unlockMac
    ]

    let onSetUp: () -> Void
    let onClose: () -> Void

    var body: some View {
        KitSheet(title: "With Your Own Mac", onClose: onClose) {
            KitScrollPage {
                KitCard {
                    ForEach(Self.functions) { function in
                        KitRow(glyph: function.glyph, title: function.title, subtitle: function.sentence)
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                KitPrimaryButton(title: "Set Up My Mac", action: onSetUp)
                    .accessibilityIdentifier("sample.setUpMac")
                    .frame(maxWidth: KitMetrics.sheetWidth)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background { KitBottomEdge() }
            }
        }
    }
}
