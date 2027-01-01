import SwiftUI

private let palette = KitPalette.standard

enum KitStepState: CaseIterable, Sendable {
    case next
    case now
    case done

    var color: Color {
        switch self {
        case .next: palette.textSecondary.color
        case .now: palette.textAction.color
        case .done: palette.textReady.color
        }
    }
}

struct KitStepPlace: Equatable, Sendable {
    let number: Int
    let count: Int

    var index: String {
        Self.digits(number)
    }

    var short: String {
        "\(Self.digits(number)) / \(Self.digits(count))"
    }

    private static func digits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    func spoken(_ state: KitStepState) -> LocalizedStringResource {
        switch state {
        case .next, .now: "Step \(number) of \(count)"
        case .done: "Step \(number) of \(count), done"
        }
    }
}

struct KitStepIndex: View {
    let place: KitStepPlace
    let state: KitStepState
    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 22

    var body: some View {
        ZStack(alignment: .leading) {
            Text(verbatim: place.index)
                .monospaced()
                .opacity(state == .done ? 0 : 1)
            Image(systemName: "checkmark")
                .opacity(state == .done ? 1 : 0)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(state.color)
        .frame(minWidth: width, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(place.spoken(state)))
    }
}

struct KitStepRow<Control: View>: View {
    private let place: KitStepPlace
    private let state: KitStepState
    private let title: Text
    private let detail: Text?
    private let control: Control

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
        let words = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        parts {
            words {
                KitStepIndex(place: place, state: state)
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
}

extension KitStepRow where Control == EmptyView {
    init(_ number: Int, of count: Int, title: Text, detail: Text? = nil, state: KitStepState) {
        self.init(number, of: count, title: title, detail: detail, state: state) { EmptyView() }
    }
}
