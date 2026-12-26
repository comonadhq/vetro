import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Pull of the Keyboard")
struct KeyboardPullTests {
    @Test("The keys follow the thumb up and down [control:keyboard-pull-follows]", arguments: [
        KeyboardPull.Goal.show: [(0, 0), (-70, 0.5), (-200, 1), (40, 0)],
        .hide: [(0, 1), (80, 0.5), (200, 0), (-40, 1)]
    ] as [KeyboardPull.Goal: [(CGFloat, CGFloat)]])
    func keysFollowTheThumb(goal: KeyboardPull.Goal, places: [(CGFloat, CGFloat)]) {
        for (translation, share) in places {
            var pull = KeyboardPull(goal: goal, keysHeight: 200)
            pull.moved(by: CGSize(width: 30, height: translation))
            #expect(abs(pull.shownShare - share) < 0.001)
        }
    }

    struct Lift: Sendable {
        let travel: CGFloat
        var speed: CGFloat = 0
        let reaches: Bool
    }

    @Test("The lift decides, and a pull back cancels [control:keyboard-pull-lift]", arguments: [
        Lift(travel: 40, reaches: true),
        Lift(travel: 39, reaches: false),
        Lift(travel: 10, speed: 501, reaches: true),
        Lift(travel: 0, speed: 900, reaches: false),
        Lift(travel: -20, speed: 900, reaches: false),
        Lift(travel: 120, speed: -501, reaches: false),
        Lift(travel: 120, speed: -499, reaches: true)
    ])
    func liftDecides(lift: Lift) {
        for goal in [KeyboardPull.Goal.show, .hide] {
            let sign: CGFloat = goal == .show ? -1 : 1
            var pull = KeyboardPull(goal: goal, keysHeight: goal == .show ? 200 : 175)
            pull.moved(by: CGSize(width: 0, height: sign * 90))
            pull.moved(by: CGSize(width: 0, height: sign * lift.travel))
            #expect(pull.reachesGoal(speed: CGSize(width: 0, height: sign * lift.speed)) == lift.reaches, "\(goal)")
        }
    }

    @Test("Only an upright pull counts [control:keyboard-pull-upright]")
    func onlyAnUprightPullCounts() {
        #expect(KeyboardPull.starts(with: CGSize(width: 8, height: -9)))
        #expect(!KeyboardPull.starts(with: CGSize(width: 9, height: -8)))
    }

    @Test("A touch on keys that still follow the thumb reaches nothing below [control:keyboard-pull-no-touch]")
    @MainActor
    func pulledKeysLetNoTouchThrough() async throws {
        var pull = KeyboardPull(goal: .show, keysHeight: 200)
        pull.moved(by: CGSize(width: 0, height: -200))
        let size = CGSize(width: 300, height: 400)
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
            let host = UIHostingController(rootView: ZStack(alignment: .bottom) {
                Picture()
                Color.blue.frame(height: 200).modifier(PulledKeys(pull: pull, way: 200, areReady: false))
            })
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            @MainActor func reachesThePicture(_ y: CGFloat) -> Bool {
                window.hitTest(CGPoint(x: 150, y: y), with: nil) is PictureView
            }
            try await waitForClientCondition(label: "the picture above the keys") {
                window.layoutIfNeeded()
                return reachesThePicture(100)
            }
            #expect(!reachesThePicture(210))
            #expect(!reachesThePicture(300))
        }
    }

    private final class PictureView: UIView {}

    private struct Picture: UIViewRepresentable {
        func makeUIView(context _: Context) -> PictureView {
            PictureView()
        }

        func updateUIView(_: PictureView, context _: Context) {}
    }
}
