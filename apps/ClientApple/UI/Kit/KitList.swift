import SwiftUI

private let palette = KitPalette.standard

extension View {
    func kitListPage() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .frame(maxWidth: KitMetrics.sheetWidth + 2 * KitMetrics.rowInset)
            .frame(maxWidth: .infinity)
    }

    func kitListSection(isFirst: Bool = false) -> some View {
        listSectionMargins(.horizontal, KitMetrics.rowInset)
            .listSectionMargins(.top, isFirst ? KitMetrics.pageTop : 0)
            .listSectionMargins(.bottom, KitMetrics.sectionSpacing)
    }

    func kitListRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(palette.card.color)
            .listRowSeparatorTint(palette.divider.color)
    }

    func kitListHeader() -> some View {
        padding(.bottom, KitMetrics.captionSpacing)
            .listRowInsets(EdgeInsets())
    }

    func kitListFooter() -> some View {
        padding(.top, KitMetrics.captionSpacing)
            .listRowInsets(EdgeInsets())
    }
}
