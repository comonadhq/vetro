import SwiftUI

struct PageRow: Hashable {
    let top: CGFloat
    let bottom: CGFloat

    var middle: CGFloat {
        (top + bottom) / 2
    }

    func isCutWell(at height: CGFloat) -> Bool {
        abs(height - middle) <= (bottom - top) / 4
    }
}

enum PageCut {
    static let space = "vetro.pageCut"

    static func height(upTo highest: CGFloat, rows: Set<PageRow>) -> CGFloat {
        guard !rows.contains(where: { $0.isCutWell(at: highest) }) else {
            return highest
        }
        return rows.map(\.middle).filter { $0 <= highest }.max() ?? highest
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
