import SwiftUI

private let palette = KitPalette.standard

struct MacChoiceList: View {
    let store: WorkspaceStore
    let onChoose: (PairedHostRecord) -> Void

    @State private var isOpen: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let mostOpenRows = 3

    init(store: WorkspaceStore, isOpen: Bool = false, onChoose: @escaping (PairedHostRecord) -> Void) {
        self.store = store
        self.onChoose = onChoose
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let groups = store.macChoiceGroups
        let count = groups.reduce(0) { $0 + $1.choices.count }
        if count > 1 {
            VStack(spacing: 10) {
                if isOpen || (count <= Self.mostOpenRows && !dynamicTypeSize.isAccessibilitySize) {
                    KitSectionHeader(title: "Switch Mac")
                        .pageRow()
                    ForEach(groups) { group in
                        if groups.count > 1 {
                            groupName(group)
                                .pageRow()
                        }
                        KitCard {
                            ForEach(group.choices) { choice in
                                TailnetStallScope(phase: choice.facts.reach) { isStalled, _ in
                                    row(isStalled ? choice.afterStall : choice)
                                        .pageRow()
                                }
                            }
                        }
                    }
                } else {
                    KitCard {
                        KitRow(title: "Switch Mac", action: { isOpen = true }, trailing: {
                            Image(systemName: "chevron.down")
                                .foregroundStyle(palette.textSecondary.color)
                                .accessibilityHidden(true)
                        })
                        .accessibilityIdentifier("macChoice.open")
                        .pageRow()
                    }
                }
            }
            .task(id: isOpen) { await store.keepMacChoicesFresh() }
        }
    }

    private func groupName(_ group: MacChoiceGroup) -> some View {
        (group.name.map { Text(verbatim: $0) } ?? Text("Ungrouped"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ choice: MacChoice) -> some View {
        KitRow(
            glyph: KitRowGlyph(
                systemImage: MacDeviceKind.resolve(for: choice.host).systemImage,
                tint: choice.isPresent || choice.canSwitch ? .blue : .gray
            ),
            verbatimTitle: choice.name,
            subtitle: choice.detail,
            action: choice.canSwitch ? { onChoose(choice.host) } : nil,
            trailing: {
                HStack(spacing: 6) {
                    Text(choice.state)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if choice.isPresent {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(palette.textAction.color)
                            .accessibilityHidden(true)
                    }
                }
            }
        )
        .accessibilityElement(children: choice.canSwitch ? .contain : .combine)
        .accessibilityAddTraits(choice.isPresent ? .isSelected : [])
        .accessibilityIdentifier("macChoice.\(choice.host.hostName)")
    }
}
