import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("The trackpad at rest", .serialized, .timeLimit(.minutes(1)))
struct TrackpadRestTests {
    private static let bounds = CGRect(x: 0, y: 0, width: 320, height: 200)
    private static let dotCount = 20 * 12

    struct Strength: Sendable {
        let takesInput: Bool
        let isDark: Bool
        let hasMoreContrast: Bool
        let opacity: Float
    }

    @Test("Still dots cost no frame and stay after a touch [control:trackpad-dots-rest]")
    func stillDotsCostNoFrame() async throws {
        let view = TrackpadControlUIView(store: ApprovalFixture.makeConnectedStore())
        view.frame = Self.bounds
        try await TestWindowLease.withWindow(frame: Self.bounds) { window in
            window.addSubview(view)
            view.layoutIfNeeded()
            let renderer = view.dotRenderer
            @MainActor func isAtRest() -> Bool {
                renderer.restingDotCount == Self.dotCount && renderer.field.dots.count == Self.dotCount
                    && renderer.visibleDotLayerCount == 0 && !renderer.isAnimationRunning
            }
            #expect(isAtRest())

            renderer.touchesBegan([(.finger(1), CGPoint(x: 160, y: 100))])
            #expect(renderer.isAnimationRunning && renderer.visibleDotLayerCount > 0)
            renderer.touchesEnded([.finger(1)])
            for _ in 0 ..< 90 where renderer.isAnimationRunning {
                renderer.stepFrame(dt: 1.0 / 60.0)
            }
            #expect(isAtRest())

            view.frame.size.height = 120
            view.layoutIfNeeded()
            #expect(renderer.restingDotCount == renderer.field.dots.count)
            #expect(renderer.restingDotCount < Self.dotCount)
        }
    }

    @Test(
        "The still dots follow the appearance and go away while the Mac is blocked [control:trackpad-rest-opacity]",
        arguments: [
            Strength(takesInput: true, isDark: false, hasMoreContrast: false, opacity: 0.1),
            Strength(takesInput: true, isDark: true, hasMoreContrast: false, opacity: 0.08),
            Strength(takesInput: true, isDark: false, hasMoreContrast: true, opacity: 0.18),
            Strength(takesInput: true, isDark: true, hasMoreContrast: true, opacity: 0.18),
            Strength(takesInput: false, isDark: false, hasMoreContrast: false, opacity: 0),
            Strength(takesInput: false, isDark: true, hasMoreContrast: true, opacity: 0)
        ]
    )
    func strengthOfTheDots(row: Strength) {
        #expect(TrackpadRest.opacity(
            takesInput: row.takesInput,
            isDark: row.isDark,
            hasMoreContrast: row.hasMoreContrast
        ) == row.opacity)
    }

    @Test(
        "The still dots show in light and dark, and none while the Mac is blocked [control:trackpad-dots-visible]",
        arguments: [UIUserInterfaceStyle.light, .dark],
        [true, false]
    )
    func dotsAreVisible(style: UIUserInterfaceStyle, takesInput: Bool) async throws {
        let store = ApprovalFixture.makeConnectedStore()
        try await TestWindowLease.withWindow(frame: Self.bounds) { window in
            window.overrideUserInterfaceStyle = style
            let host = UIHostingController(rootView: TrackpadSurfaceView(store: store, takesInput: takesInput))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the trackpad") {
                window.layoutIfNeeded()
                return trackpad(in: window)?.dotRenderer.restingDotCount == Self.dotCount
            }
            let view = try #require(trackpad(in: window))
            let dot = try #require(view.dotRenderer.field.dots.dropFirst(100).first).restPosition
            let pixels = try RenderedPixels(window)
            let ground = pixels.color(x: Int(dot.x) + 8, y: Int(dot.y) + 8)
            let brightest = (-1 ... 1).flatMap { x in (-1 ... 1).map { y in (x, y) } }.map { x, y in
                pixels.difference(from: ground, x: Int(dot.x) + x, y: Int(dot.y) + y)
            }.max() ?? 0
            #expect(takesInput ? brightest > 12 : brightest < 4, "\(brightest)")
        }
    }

    @Test("The word shows until the first touch in three Sessions [control:trackpad-word-three-sessions]")
    func wordShowsInThreeSessions() async throws {
        let suite = "vetro.test.trackpad-word.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: TouchGestureGuidePreference.dismissedStorageKey)

        let unused = try await FirstPracticeTests.connect(defaults)
        #expect(unused.showsTrackpadWord)
        await unused.disconnect(reason: "test complete")

        for session in 1 ... 4 {
            let store = try await FirstPracticeTests.connect(defaults)
            #expect(store.showsTrackpadWord == (session <= 3), "\(session)")
            touch(store)
            #expect(!store.showsTrackpadWord, "\(session)")
            touch(store)
            store.practiceAgain()
            store.closeGuideCard()
            #expect(!store.showsTrackpadWord, "\(session)")
            await store.disconnect(reason: "test complete")
        }
        #expect(defaults.integer(forKey: TrackpadWordPreference.storageKey) == 3)
    }

    @Test("A guide card, a block and the speed card take the place of the word [control:trackpad-word-room]")
    func wordMakesRoom() async throws {
        let suite = "vetro.test.trackpad-word.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await FirstPracticeTests.connect(defaults)
        #expect(store.visibleGuideCard != nil && !store.showsTrackpadWord)
        store.closeGuideCard()
        #expect(store.showsTrackpadWord)
        store.handleIncomingInputBlock(.passwordField)
        #expect(!store.showsTrackpadWord && !store.takesTrackpadInput)
        store.handleIncomingInputBlock(nil)
        #expect(store.showsTrackpadWord)
        store.screenState.isSpeedCardOpen = true
        #expect(!store.showsTrackpadWord)
        await store.disconnect(reason: "test complete")
    }

    private func touch(_ store: WorkspaceStore) {
        let view = TrackpadControlUIView(store: store)
        view.frame = Self.bounds
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        view.touchesBegan([finger], with: nil)
        view.touchesEnded([finger], with: nil)
    }

    private func trackpad(in view: UIView) -> TrackpadControlUIView? {
        view as? TrackpadControlUIView ?? view.subviews.lazy.compactMap(trackpad).first
    }
}
