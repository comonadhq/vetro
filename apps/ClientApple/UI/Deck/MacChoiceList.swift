import SwiftUI

private let palette = KitPalette.standard

struct MacChoiceList: View {
    let store: WorkspaceStore
    let onChoose: (PairedHostRecord) -> Void

    @State private var isOpen: Bool

    init(store: WorkspaceStore, isOpen: Bool = false, onChoose: @escaping (PairedHostRecord) -> Void) {
        self.store = store
        self.onChoose = onChoose
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let groups = store.macChoiceGroups
        let choices = groups.flatMap(\.choices)
        if choices.count > 1 {
            VStack(spacing: 10) {
                if isOpen {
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
                            HStack(spacing: 8) {
                                Text(verbatim: names(of: choices.filter { !$0.isPresent }))
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(palette.textSecondary.color)
                        })
                        .accessibilityIdentifier("macChoice.open")
                        .pageRow()
                    }
                }
            }
            .task(id: isOpen) { await store.keepMacChoicesFresh() }
        }
    }

    private func names(of choices: [MacChoice]) -> String {
        choices.map(\.name).formatted(.list(type: .and))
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
            glyph: store.macGlyph(
                for: choice.host,
                tint: choice.isPresent || choice.canSwitch ? .blue : .gray
            ),
            verbatimTitle: choice.name,
            verbatimSubtitle: String(localized: choice.detail),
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
