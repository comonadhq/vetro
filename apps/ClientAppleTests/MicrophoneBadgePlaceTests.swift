import SwiftUI
import Testing
@testable import VetroClient

@Suite("The red microphone badge and the tools of the V button")
struct MicrophoneBadgePlaceTests {
    struct Screen: Sendable {
        let size: CGSize
        let safeArea: EdgeInsets
    }

    nonisolated static let screens = [
        Screen(
            size: CGSize(width: 375, height: 667),
            safeArea: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0)
        ),
        Screen(size: CGSize(width: 667, height: 375), safeArea: EdgeInsets()),
        Screen(
            size: CGSize(width: 393, height: 852),
            safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        ),
        Screen(
            size: CGSize(width: 852, height: 393),
            safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        ),
        Screen(
            size: CGSize(width: 1210, height: 834),
            safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)
        )
    ]

    @Test(
        "The tools of the V button open below the badge, for both hands [control:mic-badge-tools]",
        arguments: screens, [true, false]
    )
    func toolsOpenBelowTheBadge(screen: Screen, hasGamepad: Bool) {
        for view in ScreenView.allCases {
            for isLeftHanded in [true, false] {
                var snapshot = FoldGeometrySnapshot(
                    containerSize: screen.size,
                    safeArea: screen.safeArea,
                    view: view,
                    isPad: screen.size.width > 1000,
                    showsShortcutBar: true,
                    isLeftHanded: isLeftHanded
                ).playing(hasGamepad: hasGamepad)
                let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
                let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
                snapshot.badgeRow = FoldGeometryAdapter.topRow(of: layout, snapshot: snapshot) + MicrophoneBadge.height
                let badgeEnd = screen.safeArea.top + snapshot.badgeRow
                let list = FoldGeometryAdapter.toolListFrame(for: button, snapshot: snapshot)
                #expect(list.minY >= badgeEnd)
                #expect(list.height >= 120)
                #expect(list.maxY <= screen.size.height - screen.safeArea.bottom)
                if FoldGeometryAdapter.fanFits(above: button, snapshot: snapshot) {
                    #expect(button.y - ToolFanGeometry.reach >= badgeEnd)
                }
            }
        }
    }
}
