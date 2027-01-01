import SwiftUI

struct MessageStart: Layout {
    let start: CGFloat
    let isLow: Bool

    static func top(of height: CGFloat, in room: CGFloat, start: CGFloat, isLow: Bool) -> CGFloat {
        max(0, isLow ? room - height : min(start, room - height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let room = ProposedViewSize(bounds.size)
        for subview in subviews {
            let height = subview.sizeThatFits(room).height
            let top = Self.top(of: height, in: bounds.height, start: start, isLow: isLow)
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top, proposal: room)
        }
    }
}
