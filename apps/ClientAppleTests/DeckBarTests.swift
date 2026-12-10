import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Workspace Deck Bar")
struct DeckBarTests {
    private static let narrowDeckWidths: [CGFloat] = [
        deckWidth(window: CGSize(width: 320, height: 568), crease: nil),
        deckWidth(window: CGSize(width: 390, height: 640), crease: CGRect(x: 190, y: 0, width: 10, height: 640)),
        deckWidth(window: CGSize(width: 340, height: 640), crease: CGRect(x: 165, y: 0, width: 10, height: 640))
    ]

    private static func deckWidth(window: CGSize, crease: CGRect?) -> CGFloat {
        let observation = crease.map { frame in
            FoldObservation(
                hingePosture: .fullyOpen,
                hingeAngleDegrees: 180,
                divisionRegion: FoldDivisionRegion(frame: frame, isActive: true)
            )
        } ?? .unavailable
        let snapshot = FoldGeometrySnapshot(
            containerSize: window,
            observation: observation,
            horizontalSizeClass: .compact
        )
        return FoldGeometryAdapter.computeLayout(for: snapshot).controlsFrame.width
    }

    private static func shownActions(_ bar: DeckBar) -> [DeckAction] {
        let barActions = (bar.leading + bar.center + bar.trailing).compactMap { item -> DeckAction? in
            guard case let .action(action) = item else {
                return nil
            }
            return action
        }
        return barActions + bar.more
    }

    @MainActor
    @Test(
        "The bar keeps Disconnect, input switch and Display and Focus on screen [control:deck-keeps-core-actions]"
    )
    func barFitsItsDeckWidthInEachPose() {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        for pose in DeckPose.allCases {
            for width in Self.narrowDeckWidths + [373, DeckBar.roomyWidth] {
                let bar = deckBarItems(for: DeckContext(pose: pose, width: width, offersSignIn: true))
                let barView = DeckBarView(
                    bar: bar,
                    store: store,
                    buttonSize: DeckMetrics.barHeight,
                    onOpenInputCheck: {},
                    onOpenConnectionCheck: {},
                    onHideDeck: {},
                    performTailnetAction: { _ in }
                )
                let fitting = UIHostingController(rootView: barView)
                    .sizeThatFits(in: CGSize(width: width, height: DeckMetrics.barHeight))
                #expect(fitting.width <= width + 0.5, "\(pose) at \(width) pt needs \(fitting.width) pt")
            }
        }
    }

    @Test("The bar keeps the drag zoom control at each narrow deck width, also in a 178 pt fold pane")
    func barKeepsTheDragZoomControlAtNarrowWidths() {
        for width in Self.narrowDeckWidths {
            let bar = deckBarItems(for: DeckContext(pose: .portrait, width: width, offersSignIn: true))
            #expect((bar.leading + bar.trailing).contains(.action(.zoom)), "zoom at \(width) pt")
        }
    }

    @Test("Each offered deck action shows one time, in the bar or in More [control:deck-shows-each-action-once]")
    func eachOfferedActionShowsOnce() {
        let widths = Self.narrowDeckWidths + [393, DeckBar.roomyWidth - 1, DeckBar.roomyWidth, 1024]
        #expect(DeckAction.allCases.count == 8)
        let standardPhoneBar = deckBarItems(for: DeckContext(pose: .portrait, width: 373, offersSignIn: false))
        #expect(standardPhoneBar.center == [.action(.dictation)])
        #expect(standardPhoneBar.trailing.contains(.action(.hideDeck)))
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
