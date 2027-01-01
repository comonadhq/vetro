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

    private var offersConfirmation: Bool {
        ask.problem != nil && store.canOfferBiometricReconfirm
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize && !isShort || offersConfirmation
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
            HStack(spacing: 6) { buttons }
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

    @ViewBuilder private var buttons: some View {
        if ask.nextStep != nil {
            button("Continue") { store.continueAsk(after: ask.id) }
                .accessibilityIdentifier("ask.continue")
        }
        if offersConfirmation {
            button("Confirm on Mac") {
                Task {
                    await store.stopAsk()
                    await store.requestBiometricReconfirm()
                }
            }
            .accessibilityIdentifier("ask.confirmOnMac")
        }
        button(ask.isRunning ? "Stop" : "Close") { Task { await store.stopAsk() } }
            .accessibilityIdentifier("ask.stop")
    }

    private func button(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        KitTap(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textAction.color)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }
}
