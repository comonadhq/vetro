import SwiftUI

struct DisplayShortcuts: View {
    let choices: [DisplayShortcut]
    let isEnabled: Bool
    let select: (UInt32) -> Void
    var asList = false

    private let palette = KitPalette.standard

    var body: some View {
        let layout = asList ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(choices) { choice in
                Button { select(choice.id) } label: {
                    label(choice)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: choice.title))
                .accessibilityAddTraits(choice.isSelected ? .isSelected : [])
                .accessibilityIdentifier("workspace.display.\(choice.id)")
            }
        }
        .padding(5)
        .disabled(!isEnabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(VetroFunction.displays.title))
    }

    private func label(_ choice: DisplayShortcut) -> some View {
        let layout = asList ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 4))
        let color = choice.isSelected ? palette.textAction.color : palette.textPrimary.color
        return layout {
            Image(systemName: choice.isVirtual ? "rectangle.inset.filled" : "display")
                .font(.body.weight(.medium))
                .overlay(alignment: .bottomTrailing) {
                    if choice.isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(palette.card.color, palette.textAction.color)
                            .font(.caption.weight(.bold))
                            .offset(x: 6, y: 2)
                    }
                }
            Text(verbatim: choice.title)
                .font(asList ? .body.weight(.medium) : .caption.weight(.semibold))
                .lineLimit(asList ? nil : 1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(color)
        .padding(.horizontal, asList ? 14 : 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: asList ? 48 : 56, alignment: asList ? .leading : .center)
        .background(color.opacity(choice.isSelected ? 0.13 : 0), in: .rect(cornerRadius: KitRadius.inner))
        .contentShape(.rect)
    }
}
