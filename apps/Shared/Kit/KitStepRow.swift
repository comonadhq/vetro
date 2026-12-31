import SwiftUI

private let palette = KitPalette.standard

enum KitStepState: CaseIterable, Sendable {
    case next
    case now
    case done
}

struct KitStepPlace: Equatable, Sendable {
    let number: Int
    let count: Int

    var index: String {
        number.formatted(.number.precision(.integerLength(2...)).grouping(.never))
    }

    func spoken(_ state: KitStepState) -> LocalizedStringResource {
        switch state {
        case .next, .now: "Step \(number) of \(count)"
        case .done: "Step \(number) of \(count), done"
        }
    }
}

struct KitStepRow<Control: View>: View {
    private let place: KitStepPlace
    private let state: KitStepState
    private let title: Text
    private let detail: Text?
    private let control: Control

    @ScaledMetric(relativeTo: .footnote) private var indexWidth: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ number: Int,
        of count: Int,
        title: Text,
        detail: Text? = nil,
        state: KitStepState,
        @ViewBuilder control: () -> Control
    ) {
        place = KitStepPlace(number: number, count: count)
        self.state = state
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let parts = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        parts {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                index
                VStack(alignment: .leading, spacing: 3) {
                    title
                        .font(KitType.row.font.weight(.semibold))
                        .foregroundStyle(palette.textPrimary.color)
                    if let detail {
                        detail
                            .kitType(.detail)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            control
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kitAnimation(.quick, value: state)
    }

    private var index: some View {
        ZStack(alignment: .leading) {
            Text(verbatim: place.index)
                .monospaced()
                .foregroundStyle(state == .now ? palette.textAction.color : palette.textSecondary.color)
                .opacity(state == .done ? 0 : 1)
            Image(systemName: "checkmark")
                .foregroundStyle(palette.textReady.color)
                .opacity(state == .done ? 1 : 0)
        }
        .font(.footnote.weight(.semibold))
        .frame(minWidth: indexWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(place.spoken(state)))
    }
}

extension KitStepRow where Control == EmptyView {
    init(_ number: Int, of count: Int, title: Text, detail: Text? = nil, state: KitStepState) {
        self.init(number, of: count, title: title, detail: detail, state: state) { EmptyView() }
    }
}
