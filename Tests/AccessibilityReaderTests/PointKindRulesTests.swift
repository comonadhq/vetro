import CoreGraphics
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("The Kind of the Thing at a Point")
struct PointKindRulesTests {
    struct Row: Sendable {
        let chain: [String]
        let kind: PointKind?
        var isShownWindow = false
        var isInTitle = false
    }

    @Test("Each chain of roles gives one kind [control:point-kind-table]", arguments: [
        Row(chain: ["AXStaticText", "AXWebArea", "AXWindow"], kind: .page),
        Row(chain: ["AXButton", "AXGroup", "AXWebArea"], kind: .page),
        Row(chain: ["AXGroup", "AXWebArea", "AXLayoutArea"], kind: .page),
        Row(chain: ["AXButton", "AXLayoutItem", "AXLayoutArea"], kind: .movable),
        Row(chain: ["AXSlider", "AXWebArea"], kind: .movable),
        Row(chain: ["AXValueIndicator", "AXScrollBar", "AXScrollArea"], kind: .movable),
        Row(chain: ["AXScrollBar", "AXScrollArea"], kind: .page),
        Row(chain: ["AXTextField", "AXCell", "AXRow", "AXOutline"], kind: .page),
        Row(chain: ["AXTextArea", "AXScrollArea", "AXWindow"], kind: .text),
        Row(chain: ["AXTextField", "AXGroup", "AXWebArea"], kind: .text),
        Row(chain: ["AXTextField", "AXToolbar", "AXWindow"], kind: .text),
        Row(chain: ["AXTextField", "AXLayoutItem", "AXLayoutArea"], kind: .text),
        Row(chain: ["AXTextField", "AXGroup"], kind: .text),
        Row(chain: ["AXTextField/AXSecureTextField", "AXGroup", "AXWindow"], kind: nil),
        Row(chain: ["AXStaticText", "AXTextField/AXSecureTextField", "AXWebArea"], kind: nil),
        Row(chain: ["AXSplitter", "AXSplitGroup", "AXWindow"], kind: .handle),
        Row(chain: ["AXSplitter", "AXScrollArea", "AXWindow"], kind: .movable),
        Row(chain: ["AXGroup", "AXToolbar", "AXWindow"], kind: .handle),
        Row(chain: ["AXButton", "AXToolbar", "AXWindow"], kind: .page),
        Row(chain: ["AXGroup", "AXToolbar", "AXWebArea"], kind: .page),
        Row(chain: ["AXButton", "AXGroup", "AXWindow"], kind: .page),
        Row(chain: ["AXStaticText", "AXWindow"], kind: .handle, isInTitle: true),
        Row(chain: ["AXStaticText", "AXWindow"], kind: .page, isShownWindow: true, isInTitle: true),
        Row(chain: ["AXGroup", "AXToolbar", "AXWindow"], kind: .page, isShownWindow: true),
        Row(chain: ["AXSplitter", "AXSplitGroup", "AXWindow"], kind: .handle, isShownWindow: true),
        Row(chain: ["AXWindow"], kind: .unknown),
        Row(chain: ["AXGroup", "AXApplication"], kind: .unknown),
        Row(chain: [], kind: .unknown)
    ])
    func chainGivesOneKind(row: Row) {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        let parts = row.chain.map { name in
            let names = name.split(separator: "/").map(String.init)
            return PointPart(
                role: names[0],
                subrole: names.count > 1 ? names[1] : nil,
                frame: names[0] == "AXWindow" ? window : nil,
                closeButtonFrame: names[0] == "AXWindow" ? CGRect(x: 108, y: 58, width: 14, height: 14) : nil
            )
        }
        let point = CGPoint(x: 400, y: row.isInTitle ? 60 : 300)
        #expect(kind(of: parts, at: point, isShownWindow: row.isShownWindow) == row.kind)
    }

    @Test("The title ends at two times the middle of the close button [control:point-kind-title]", arguments: [
        (CGFloat(80), true), (80.1, false), (49, false)
    ])
    func titleHasAnEdge(y: CGFloat, isTitle: Bool) {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        for (button, hasButton) in [
            (CGRect(x: 108, y: 58, width: 14, height: 14), true),
            (CGRect(x: 0, y: 0, width: 14, height: 14), false),
            (nil, false)
        ] {
            let part = PointPart(role: "AXWindow", frame: window, closeButtonFrame: button)
            #expect(part.hasTitle(at: CGPoint(x: 400, y: y)) == (isTitle && hasButton))
        }
    }

    struct Numbers: Sendable {
        let character: Int
        let start: Int
        let count: Int
        let isSelected: Bool
    }

    @Test("The numbers of an app cannot stop the Mac [control:point-kind-numbers]", arguments: [
        Numbers(character: 5, start: 5, count: 1, isSelected: true),
        Numbers(character: 6, start: 5, count: 1, isSelected: false),
        Numbers(character: 4, start: 5, count: 1, isSelected: false),
        Numbers(character: 5, start: 5, count: -1, isSelected: false),
        Numbers(character: .max, start: .max, count: .max, isSelected: true),
        Numbers(character: .max, start: 1, count: .max, isSelected: true),
        Numbers(character: .max, start: .min, count: .max, isSelected: false),
        Numbers(character: -1, start: -1, count: 5, isSelected: false),
        Numbers(character: .min, start: .max, count: .max, isSelected: false)
    ])
    func numbersOfAnAppAreSafe(row: Numbers) {
        #expect(PointKindRules.isSelected(row.character, from: row.start, count: row.count) == row.isSelected)
    }

    @Test("A walk of 40 levels ends with no kind [control:point-kind-limits]")
    func longWalkEnds() {
        for (levels, kind) in [(38, PointKind.text), (39, .unknown), (400, .unknown)] {
            let groups = [PointPart](repeating: PointPart(role: "AXGroup"), count: levels)
            let parts = [PointPart(role: "AXTextField")] + groups
            #expect(self.kind(of: parts) == kind)
        }
        let deep = [PointPart](repeating: PointPart(role: "AXGroup"), count: 40) + [PointPart(role: "AXWebArea")]
        #expect(kind(of: deep) == .unknown)
    }

    private func kind(of parts: [PointPart], at point: CGPoint = .zero, isShownWindow: Bool = false) -> PointKind? {
        var walk = PointKindRules.Walk(point: point, isShownWindow: isShownWindow)
        for part in parts where !walk.isTooLong {
            switch walk.step(to: part) {
            case .goesOn: continue
            case .secret: return nil
            case let .decided(kind): return kind
            }
        }
        return walk.kindAtTheTop
    }
}
