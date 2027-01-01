import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct AskStripView: View {
    let store: WorkspaceStore
    let ask: ClientAsk

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isShort: Bool {
        dynamicTypeSize.isAccessibilitySize && ask.fingerStep != nil
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize && !isShort
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                if ask.isRunning {
                    ProgressView().frame(width: 30, height: 30).accessibilityHidden(true)
                } else if !isShort {
                    KitGlyphTile(systemImage: "sparkle.magnifyingglass", tint: .blue, size: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    if !isShort {
                        Text(ask.title)
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.textPrimary.color)
                    }
                    Text(verbatim: store.sentence(of: ask))
                        .fontWeight(isShort ? .semibold : nil)
                        .foregroundStyle((isShort ? palette.textPrimary : palette.textSecondary).color)
                    if ask.fingerStep?.isFoundByAI == true {
                        Text("An AI found this, and it can be wrong.")
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityHint(ask.fingerStep == nil ? Text(verbatim: "") : Text(ClientAsk.fingerReason))
            }
            if ask.nextStep != nil {
                KitTap {
                    store.continueAsk(after: ask.id)
                } label: {
                    Text("Continue")
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.textAction.color)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("ask.continue")
            }
            KitTap {
                Task { await store.stopAsk() }
            } label: {
                Text(ask.isRunning ? "Stop" : "Close")
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.textAction.color)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("ask.stop")
        }
        .font(.footnote)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 560)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
        )
        .contentShape(.rect)
        .onTapGesture {}
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask.strip")
    }
}
