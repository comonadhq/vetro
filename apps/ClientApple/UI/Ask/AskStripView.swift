import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct AskStripView: View {
    let store: WorkspaceStore
    let ask: ClientAsk

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var title: LocalizedStringResource {
        if ask.problem != nil {
            return "Ask Did Not Start"
        }
        return if case let .ended(end) = ask.state { end.title } else { "Looking at the Screen" }
    }

    private var sentence: LocalizedStringResource {
        if let problem = ask.problem {
            return problem
        }
        if let step = ask.fingerStep {
            return step.target.fingerLine(touchesPicture: store.touchesPicture)
        }
        return if case let .ended(end) = ask.state {
            end.sentence(on: ask.macName)
        } else {
            "\(ask.macName) looks for: \(ask.request)"
        }
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                if ask.isRunning {
                    ProgressView().frame(width: 30, height: 30)
                } else {
                    KitGlyphTile(systemImage: "sparkle.magnifyingglass", tint: .orange, size: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(sentence)
                        .foregroundStyle(palette.textSecondary.color)
                    if ask.fingerStep?.isFoundByAI == true {
                        Text("An AI found this, and it can be wrong.")
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityHint(ask.fingerStep.map { Text($0.target.fingerReason) } ?? Text(verbatim: ""))
            }
            Button {
                Task { await store.stopAsk() }
            } label: {
                Text(ask.isRunning ? "Stop" : "Close")
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.textAction.color)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ask.stop")
        }
        .font(.footnote)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 560)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous)
        )
        .contentShape(.rect)
        .onTapGesture {}
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask.strip")
        .kitAnnouncing(ask.isRunning ? nil : sentence)
    }
}
