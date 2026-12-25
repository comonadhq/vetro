import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct JobStripView: View {
    let store: WorkspaceStore
    let board: JobBoard
    var closesPage = false
    var sideInset: CGFloat = 12

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                mark
                VStack(alignment: .leading, spacing: 1) {
                    Text(board.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(verbatim: board.detail(on: store.jobs.macName))
                        .foregroundStyle(palette.textSecondary.color)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            button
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
        .padding(.horizontal, sideInset)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("job.strip")
    }

    @ViewBuilder private var mark: some View {
        if case let .running(.percent(percent)) = board.state?.phase, !board.isLost {
            ProgressRing(share: Double(percent) / 100)
                .frame(width: 26, height: 26)
                .padding(2)
        } else {
            KitGlyphTile(systemImage: board.glyph.systemImage, tint: board.glyph.tint, size: 30)
        }
    }

    @ViewBuilder private var button: some View {
        if board.isOver {
            stripButton("Close") { store.finishJob() }
        } else if board.dialog != nil {
            stripButton("Review") { store.openJobQuestion(closingPages: closesPage) }
                .accessibilityHint(Text("Opens the question. It presses no button."))
                .accessibilityIdentifier("job.review")
        } else {
            stripButton("Stop") {
                Task { await store.stopFollowing() }
            }
            .accessibilityLabel(Text("Stop Following"))
            .accessibilityHint(Text("The Mac app goes on."))
        }
    }

    private func stripButton(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textAction.color)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct ProgressRing: View {
    let share: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(palette.textSecondary.color.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: share)
                .stroke(KitTint.blue.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: share)
        .accessibilityHidden(true)
    }
}

struct MacAskStrip: View {
    let store: WorkspaceStore
    var sideInset: CGFloat = 12

    var body: some View {
        if let card = store.approvalCard {
            ApprovalStripView(store: store, card: card, closesPage: true, sideInset: sideInset)
        } else if let board = store.jobNews {
            JobStripView(store: store, board: board, closesPage: true, sideInset: sideInset)
        }
    }
}
