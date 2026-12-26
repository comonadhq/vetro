import SwiftUI

struct KitBannerLayout: Layout {
    private static let iconSpacing: CGFloat = 10
    private static let spacing: CGFloat = 4
    private static let buttonHeight: CGFloat = 44
    private static let twoLines = 2.5

    private struct Plan {
        var size: CGSize
        var frames: [CGRect]
    }

    let isLargeText: Bool

    private var rowSpacing: CGFloat {
        isLargeText ? 8 : 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        plan(for: subviews, width: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (subview, frame) in zip(subviews, plan(for: subviews, width: bounds.width).frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func plan(for subviews: Subviews, width: CGFloat?) -> Plan {
        guard subviews.count > 1 else {
            return Plan(size: .zero, frames: [])
        }
        let icon = subviews[0].sizeThatFits(.unspecified)
        let text = subviews[1]
        let buttons = subviews.dropFirst(2).map { $0.sizeThatFits(.unspecified) }
        let start = icon.width + Self.iconSpacing
        let buttonsWidth = buttons.reduce(0) { $0 + $1.width + Self.spacing }
        let line = text.sizeThatFits(.unspecified)
        let width = width ?? start + line.width + buttonsWidth
        let beside = width - start - buttonsWidth
        let isLong = isLargeText
            ? line.width > beside : height(of: text, width: beside) > line.height * Self.twoLines
        let isStacked = !buttons.isEmpty && (beside <= 0 || isLong)
        let textWidth = max(isStacked ? width - start : beside, 0)
        let textHeight = height(of: text, width: textWidth)
        let height = max(Self.buttonHeight, icon.height, textHeight)
        let head = Plan(size: CGSize(width: start + textWidth, height: height), frames: [
            CGRect(origin: CGPoint(x: 0, y: (height - icon.height) / 2), size: icon),
            CGRect(x: start, y: (height - textHeight) / 2, width: textWidth, height: textHeight)
        ])
        return isStacked ? stack(buttons, below: head) : put(buttons, beside: head)
    }

    private func height(of text: LayoutSubview, width: CGFloat) -> CGFloat {
        text.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    }

    private func put(_ buttons: [CGSize], beside head: Plan) -> Plan {
        var plan = head
        for button in buttons {
            let origin = CGPoint(x: plan.size.width + Self.spacing, y: (head.size.height - button.height) / 2)
            plan.frames.append(CGRect(origin: origin, size: button))
            plan.size.width = origin.x + button.width
        }
        return plan
    }

    private func stack(_ buttons: [CGSize], below head: Plan) -> Plan {
        var plan = head
        let rowWidth = buttons.reduce(-Self.spacing) { $0 + $1.width + Self.spacing }
        guard rowWidth <= head.size.width else {
            for button in buttons {
                let origin = CGPoint(x: head.size.width - button.width, y: plan.size.height + rowSpacing)
                plan.frames.append(CGRect(origin: origin, size: button))
                plan.size.height = origin.y + button.height
            }
            return plan
        }
        var x = head.size.width - rowWidth
        for button in buttons {
            plan.frames.append(CGRect(origin: CGPoint(x: x, y: head.size.height + rowSpacing), size: button))
            x += button.width + Self.spacing
        }
        plan.size.height += rowSpacing + (buttons.map(\.height).max() ?? 0)
        return plan
    }
}
