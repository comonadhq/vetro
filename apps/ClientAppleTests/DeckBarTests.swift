import CoreGraphics
import Testing
@testable import VetroClient

@Suite("Workspace Deck Bar")
struct DeckBarTests {
    private static let coreActions: [DeckAction] = [.disconnect, .inputSwitch, .displayFocus]

    private static func shownActions(_ bar: DeckBar) -> [DeckAction] {
        let barActions = (bar.leading + bar.trailing).compactMap { item -> DeckAction? in
            guard case let .action(action) = item else {
                return nil
            }
            return action
        }
        return barActions + bar.more
    }

    @Test(
        "Disconnect, input switch and Display and Focus show once per pose and width [control:deck-keeps-core-actions]"
    )
    func coreActionsStayOnScreenInEachPoseAndWidth() {
        for pose in DeckPose.allCases {
            for width in [CGFloat(320), 393, 1024] {
                for offersSignIn in [false, true] {
                    let context = DeckContext(pose: pose, width: width, offersSignIn: offersSignIn)
                    let shown = Self.shownActions(deckBarItems(for: context))
                    for action in Self.coreActions {
                        #expect(shown.count { $0 == action } == 1, "\(action) in \(context)")
                    }
                }
            }
        }
    }

    @Test("Each offered deck action shows one time, in the bar or in More [control:deck-shows-each-action-once]")
    func eachOfferedActionShowsOnce() {
        let widths = [CGFloat(320), 393, DeckBar.roomyWidth - 1, DeckBar.roomyWidth, 1024]
        for pose in DeckPose.allCases {
            for width in widths {
                for offersSignIn in [false, true] {
                    let context = DeckContext(pose: pose, width: width, offersSignIn: offersSignIn)
                    let shown = Self.shownActions(deckBarItems(for: context))
                    for action in DeckAction.allCases {
                        let expected = action == .signIn && !offersSignIn ? 0 : 1
                        #expect(shown.count { $0 == action } == expected, "\(action) in \(context)")
                    }
                }
            }
        }
    }
}
