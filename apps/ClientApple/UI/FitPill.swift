import SwiftUI

private let palette = KitPalette.standard

struct FitPill: View {
    let store: WorkspaceStore
    let content: FitPillContent

    @State private var rest = TapRest()

    var body: some View {
        switch content {
        case .offer:
            KitTap(action: start) {
                label {
                    Image(systemName: VetroFunction.vetroDisplay.glyph.systemImage)
                        .accessibilityHidden(true)
                    Text(VetroFunction.vetroDisplay.title)
                }
            }
            .accessibilityHint(Text(VetroFunction.vetroDisplay.sentence))
            .accessibilityIdentifier("workspace.fitPill")
            .accessibilityShowsLargeContentViewer {
                Label {
                    Text(VetroFunction.vetroDisplay.title)
                } icon: {
                    Image(systemName: VetroFunction.vetroDisplay.glyph.systemImage)
                }
            }
            .onAppear {
                rest.start()
                store.fitOfferShown()
            }
        case .working:
            label {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("Fitting…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("workspace.fitting")
            .kitAnnouncing("Fitting…", isInitial: true)
        }
    }

    private func label(@ViewBuilder of parts: () -> some View) -> some View {
        HStack(spacing: 6, content: parts)
            .font(.footnote.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(palette.textAction.color)
            .padding(.horizontal, 14)
            .frame(height: FoldGeometryAdapter.pillHeight)
            .kitPillSurface(palette.barButton.color)
    }

    private func start() {
        if rest.isOver() {
            store.startFit()
        }
    }
}

struct FitMessage: View {
    let store: WorkspaceStore

    static var text: LocalizedStringResource {
        "Your Mac now fits this \(ThisDevice.name). Windows go back when the Session ends."
    }

    var body: some View {
        KitBanner {
            KitBannerSymbol(systemImage: "checkmark.circle.fill", tint: .green)
        } message: {
            Text(Self.text)
        } actions: {
            KitBannerButton(title: "Undo") { store.advanceFit(.undo) }
                .accessibilityIdentifier("workspace.fitUndo")
        }
    }
}
