import SwiftUI

private let palette = KitPalette.standard

struct FanOption: Identifiable, Equatable {
    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    let isSelected: Bool
    var function: VetroFunction?
    var block: FunctionBlock?
    let tool: ScreenTool?
}

extension FunctionFacts {
    func fingerOptions(in setup: ScreenSetup) -> [FanOption] {
        [ScreenTool.pointer, .touch].map { tool in
            FanOption(
                id: tool.rawValue,
                title: tool.title,
                systemImage: tool.systemImage,
                isSelected: isSelected(tool, in: setup),
                function: tool.function,
                block: tool.function?.block(self),
                tool: tool
            )
        }
    }

    func viewOptions(in setup: ScreenSetup) -> [FanOption] {
        let isSplit = isSelected(.split, in: setup)
        return [
            FanOption(
                id: ScreenTool.split.rawValue,
                title: StartView.split.title,
                systemImage: ScreenTool.split.systemImage,
                isSelected: isSplit,
                function: .splitView,
                block: VetroFunction.splitView.block(self),
                tool: isSplit ? nil : .split
            ),
            FanOption(
                id: StartView.full.rawValue,
                title: StartView.full.title,
                systemImage: "rectangle.fill",
                isSelected: !isSplit,
                tool: isSplit ? .split : nil
            )
        ]
    }
}

struct FanSegments: View {
    let options: [FanOption]
    let stacks: Bool
    let select: (FanOption) -> Void

    private static let inset: CGFloat = 3

    var body: some View {
        let layout = stacks ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(options) { option in
                segment(option)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
    }

    private func segment(_ option: FanOption) -> some View {
        let shape = RoundedRectangle(cornerRadius: KitRadius.inner - Self.inset, style: .continuous)
        return Button {
            select(option)
        } label: {
            Group {
                if stacks {
                    FanStackedLabel(title: option.title, systemImage: option.systemImage)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: option.systemImage).frame(width: 21)
                        Text(option.title).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink(of: option))
            .padding(stacks ? 9 : 6)
            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: stacks ? nil : .infinity)
            .background {
                if option.isSelected {
                    shape.fill(KitTint.blue.solid).padding(Self.inset)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(option.block != nil)
        .accessibilityLabel(Text(option.title))
        .accessibilityHint(hint(of: option))
        .accessibilityAddTraits(option.isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.tool.\(option.id)")
        .home(of: option.function, shape: shape, tint: option.isSelected ? .white : KitTint.blue.color)
    }

    private func ink(of option: FanOption) -> Color {
        if option.block != nil {
            return palette.textSecondary.color
        }
        return option.isSelected ? .white : palette.textPrimary.color
    }

    private func hint(of option: FanOption) -> Text {
        if let block = option.block {
            return Text(verbatim: block.text)
        }
        return option.function.map { Text($0.sentence) } ?? Text(verbatim: "")
    }
}

struct FanStackedLabel: View {
    let title: LocalizedStringResource
    let systemImage: String
    var accessory: String?

    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 26)
                    Text(title).fixedSize()
                }
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let accessory {
                Image(systemName: accessory)
                    .font(.system(size: 17, weight: .semibold))
            }
        }
        .multilineTextAlignment(.leading)
        .font(.subheadline.weight(.semibold))
    }
}
