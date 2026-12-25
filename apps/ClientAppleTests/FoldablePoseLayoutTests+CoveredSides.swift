import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

extension FoldablePoseLayoutTests {
    private static let closedFoldable = CGSize(width: 466, height: 678)

    private static func closedFoldable(view: ScreenView, showsShortcutBar: Bool = false) -> FoldGeometrySnapshot {
        FoldGeometrySnapshot(
            containerSize: closedFoldable,
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            view: view,
            showsShortcutBar: showsShortcutBar
        )
    }

    @Test(
        "No Mac key is in the covered side of a closed foldable [control:mac-keys-covered-side]",
        arguments: ScreenView.allCases, [true, false]
    )
    func macKeysLeaveTheCoveredSide(view: ScreenView, showsShortcutBar: Bool) throws {
        let snapshot = Self.closedFoldable(view: view, showsShortcutBar: showsShortcutBar)
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let plan = try KeyboardPlan(placement: #require(layout.keyboard), layer: .base, toolbar: .default)
        #expect(plan.keys.count > 30)
        #expect(plan.keys.allSatisfy { $0.frame.width >= 33 && $0.frame.minX >= 0 && $0.frame.maxX <= 466 - 84 })
        #expect((layout.shortcutBarFrame != nil) == showsShortcutBar)
        if let bar = layout.shortcutBarFrame {
            #expect(snapshot.coveredSides(of: bar) == EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84))
        }
    }

    @Test("A banner ends before the covered side and starts below the top edge [control:banner-covered-side]")
    func bannerLeavesTheCoveredSide() {
        let split = Self.closedFoldable(view: .split)
        let picture = FoldGeometryAdapter.computeLayout(for: split).videoFrame
        let area = FoldGeometryAdapter.bannerArea(
            in: FoldGeometryAdapter.computeLayout(for: split),
            snapshot: split,
            hasSwapButton: false
        )
        #expect(area == CGRect(x: 0, y: picture.minY, width: 466 - 84, height: picture.height))

        let landscape = FoldGeometrySnapshot(
            containerSize: CGSize(width: 874, height: 402),
            safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
            view: .full
        )
        let layout = FoldGeometryAdapter.computeLayout(for: landscape)
        #expect(FoldGeometryAdapter.bannerArea(in: layout, snapshot: landscape, hasSwapButton: false)
            == CGRect(x: 62, y: 8, width: 750, height: 163))
    }

    @Test("Open like a laptop, the Shortcut Bar stays with no trackpad [control:phone-keyboard-laptop-bar]")
    func laptopKeepsTheShortcutBar() throws {
        let snapshot = FoldGeometrySnapshot(
            containerSize: CGSize(width: 669, height: 951),
            safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            observation: FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 120,
                divisionRegion: FoldDivisionRegion(frame: CGRect(x: 0, y: 465, width: 669, height: 21), isActive: true)
            ),
            isKeyboardShown: false,
            showsShortcutBar: true,
            phoneKeyboardHeight: 335
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        guard case .tabletop = layout.pose else {
            Issue.record("Expected the picture above the keys")
            return
        }
        let keyboard = try #require(layout.keyboard)
        #expect(layout.trackpadFrame == nil)
        #expect(layout.shortcutBarFrame == CGRect(x: 0, y: keyboard.frame.minY - 48, width: 669, height: 48))
        #expect(FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot).y < 465)
    }
}
