import SwiftUI

private let palette = KitPalette.standard

struct MacTextSizePicker: View {
    let selection: MacTextSize
    let block: FunctionBlock?
    let choose: (MacTextSize) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let optionLayout = kitRowLayout(for: dynamicTypeSize)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(VetroFunction.textSize.title)
                    .font(.body)
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: VetroFunction.textSize.line(blockedBy: block))
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            optionLayout {
                ForEach(MacTextSize.allCases) { size in
                    option(size)
                }
            }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .home(.textSize)
    }

    private func option(_ size: MacTextSize) -> some View {
        let isSelected = size == selection
        return Button {
            choose(size)
        } label: {
            VStack(spacing: 6) {
                Text(verbatim: "Aa")
                    .font(.system(size: size.previewPoints, weight: .medium))
                    .frame(height: 32)
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(palette.textAction.color)
                            .accessibilityHidden(true)
                    }
                    Text(size.title)
                        .multilineTextAlignment(.center)
                }
                .font(.footnote.weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(palette.textPrimary.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(palette.canvas.color, in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? palette.textAction.color : .clear, lineWidth: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("windows.textSize.\(size.rawValue)")
    }
}

extension MacTextSize {
    var title: LocalizedStringResource {
        switch self {
        case .large: "Large"
        case .standard: "Standard"
        case .moreSpace: "More Space"
        }
    }

    fileprivate var previewPoints: CGFloat {
        switch self {
        case .large: 26
        case .standard: 21
        case .moreSpace: 17
        }
    }
}
