import SwiftUI

private let palette = KitPalette.standard

extension View {
    func kitChoiceTile(isSelected: Bool) -> some View {
        padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(palette.canvas.color, in: .rect(cornerRadius: KitRadius.inner))
            .overlay {
                RoundedRectangle(cornerRadius: KitRadius.inner)
                    .strokeBorder(isSelected ? palette.textAction.color : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: KitRadius.inner))
    }
}

struct KitChoiceTitle: View {
    let title: LocalizedStringResource
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 4) {
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(palette.textAction.color)
                    .accessibilityHidden(true)
            }
            Text(title)
                .multilineTextAlignment(.center)
        }
        .font(.footnote.weight(isSelected ? .semibold : .regular))
    }
}
