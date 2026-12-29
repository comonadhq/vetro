import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ApprovalStripView: View {
    let store: WorkspaceStore
    let card: ApprovalCard
    var closesPage = false
    var sideInset: CGFloat = 12

    @Environment(\.hasRoomForApprovalSeam) private var hasRoom
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let shortResultTime = Duration.seconds(6)

    var body: some View {
        let result = card.result(on: store.approvals.macName)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                KitGlyphTile(
                    systemImage: (result?.glyph ?? .approval).systemImage,
                    tint: (result?.glyph ?? .approval).tint,
                    size: 30
                )
                lines(result)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            button
        }
        .font(.footnote)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 560)
        .background(palette.barButton.color, in: .rect(cornerRadius: KitMetrics.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: KitMetrics.cardRadius).strokeBorder(palette.divider.color, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if !dynamicTypeSize.isAccessibilitySize, hasRoom {
                ApprovalSeam(card: card, finish: store.approvals.finish).id(card.id)
            }
        }
        .contentShape(.rect)
        .onTapGesture {}
        .padding(.horizontal, sideInset)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval.strip")
        .task(id: card.phase) {
            guard card.closesByItself else {
                return
            }
            try? await Task.sleep(for: Self.shortResultTime)
            if !Task.isCancelled {
                store.closeApproval(card.id)
            }
        }
    }

    private func lines(_ result: ApprovalResult?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let result {
                Text(result.title).fontWeight(.semibold)
                Text(result.sentence).foregroundStyle(palette.textSecondary.color)
            } else if card.isAsking {
                Text("\(store.approvals.macName) asks").fontWeight(.semibold)
                HStack(spacing: 8) {
                    Text(card.request.subject.kind)
                    ApprovalTimeText(endsAt: card.endsAt)
                }
                .foregroundStyle(palette.textSecondary.color)
            } else {
                Text(card.progressText(on: store.approvals.macName)).fontWeight(.semibold)
            }
        }
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var button: some View {
        if card.phase.isOver {
            stripButton("Close") { store.finishApproval(card.id) }
        } else if card.isAsking {
            stripButton("Review") { store.openApproval(card.id, closingPages: closesPage) }
                .accessibilityHint(
                    closesPage
                        ? Text("Closes this page and opens the request. It sends no answer.")
                        : Text("Opens the request. It sends no answer.")
                )
                .accessibilityIdentifier("approval.review")
        }
    }

    private func stripButton(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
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

extension ApprovalCard {
    var isAsking: Bool {
        phase == .asking || phase == .checkingPerson
    }
}
