import SwiftUI

struct PageRow: Hashable {
    private static let widestInset: CGFloat = 24

    let top: CGFloat
    let bottom: CGFloat

    private var inset: CGFloat {
        min(Self.widestInset, (bottom - top) / 4)
    }

    func isCutWell(at height: CGFloat) -> Bool {
        (top + inset ... bottom - inset).contains(height)
    }

    func cut(upTo highest: CGFloat) -> CGFloat? {
        highest < top + inset ? nil : min(highest, bottom - inset)
    }
}

enum PageCut {
    static let space = "vetro.pageCut"

    static func height(upTo highest: CGFloat, atLeast lowest: CGFloat = 0, rows: Set<PageRow>) -> CGFloat {
        let cut = rows.compactMap { $0.cut(upTo: highest) }.max() ?? highest
        return cut < lowest ? highest : cut
    }
}

private struct PageRowsKey: PreferenceKey {
    static let defaultValue: Set<PageRow> = []

    static func reduce(value: inout Set<PageRow>, nextValue: () -> Set<PageRow>) {
        value.formUnion(nextValue())
    }
}

extension View {
    func pageRow() -> some View {
        background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(PageCut.space))
                Color.clear.preference(key: PageRowsKey.self, value: [PageRow(top: frame.minY, bottom: frame.maxY)])
            }
        }
    }

    func onPageRowsChange(_ action: @escaping (Set<PageRow>) -> Void) -> some View {
        coordinateSpace(.named(PageCut.space))
            .onPreferenceChange(PageRowsKey.self, perform: action)
    }
}
