import SwiftUI

private let palette = KitPalette.standard

enum KitCheckMark: Equatable, Sendable {
    case off
    case on
    case mixed
}

@propertyWrapper
struct KitCheckWidth: DynamicProperty {
    @ScaledMetric(relativeTo: .title2) private var circle: CGFloat = 22

    var wrappedValue: CGFloat {
        circle + 2 * KitMetrics.rowInset
    }
}

struct KitCheckRow: View {
    let title: Text
    var size: Text?
    var subtitle: Text?
    var truncatesNames = false
    var mark: KitCheckMark?
    var toggle: (() -> Void)?
    var open: (() -> Void)?

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @KitCheckWidth private var checkWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Group {
            if let open, mark != nil {
                separateActions(open: open)
            } else if let mark, let toggle {
                Button(action: toggle) { row }
                    .buttonStyle(.plain)
                    .accessibilityRepresentation { spokenSwitch(mark, toggle: toggle, speaksSubtitle: true) }
            } else if let open {
                Button(action: open) { row }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
            } else {
                row.accessibilityElement(children: .combine)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
        .containerValue(\.kitDividerLeading, mark == nil ? KitMetrics.rowInset : checkWidth)
    }

    private func separateActions(open: @escaping () -> Void) -> some View {
        ZStack(alignment: .leading) {
            Button(action: open) { row }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilitySortPriority(0)
            if let mark, let toggle {
                Button(action: toggle) {
                    Color.clear
                        .frame(width: checkWidth)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityRepresentation { spokenSwitch(mark, toggle: toggle, speaksSubtitle: false) }
                .accessibilitySortPriority(1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var row: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 0) {
            if let mark {
                Image(systemName: mark.systemImage)
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(mark == .off ? palette.textSecondary.color : .white, KitTint.blue.color)
                    .frame(width: checkWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                heading
                subtitle?
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(nameLines)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if open != nil {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.color)
                    .padding(.leading, 10)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.leading, mark == nil ? KitMetrics.rowInset : 0)
        .padding(.trailing, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
    }

    @ViewBuilder
    private var heading: some View {
        if let size {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                    sizeText(size)
                }
            } else if truncatesNames {
                HStack(spacing: 10) {
                    titleText
                    Spacer(minLength: 0)
                    sizeText(size).layoutPriority(1)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        titleText.fixedSize()
                        Spacer(minLength: 0)
                        sizeText(size).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                        sizeText(size)
                    }
                }
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        title
            .font(.body)
            .foregroundStyle(palette.textPrimary.color)
            .lineLimit(nameLines)
            .truncationMode(.middle)
    }

    private var nameLines: Int? {
        truncatesNames ? (dynamicTypeSize.isAccessibilitySize ? 3 : 1) : nil
    }

    private func sizeText(_ size: Text) -> some View {
        size
            .font(.body.monospacedDigit())
            .foregroundStyle(palette.textSecondary.color)
    }

    private func spokenSwitch(
        _ mark: KitCheckMark,
        toggle: @escaping () -> Void,
        speaksSubtitle: Bool
    ) -> some View {
        let sources = mark.sources.map { isOn in
            Binding(get: { isOn }, set: { _ in toggle() })
        }
        return Toggle(sources: sources, isOn: \.self) {
            title
            if let size {
                size
            }
            if speaksSubtitle, let subtitle {
                subtitle
            }
        }
        .disabled(!isEnabled)
    }
}

private extension KitCheckMark {
    var systemImage: String {
        switch self {
        case .off: "circle"
        case .on: "checkmark.circle.fill"
        case .mixed: "minus.circle.fill"
        }
    }

    var sources: [Bool] {
        switch self {
        case .off: [false]
        case .on: [true]
        case .mixed: [true, false]
        }
    }
}
