import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Tracking Speed", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct TrackingSpeedTests {
    @Test("Seven steps change the speed by 30 percent each, and step 4 changes nothing [control:tracking-speed-steps]")
    func stepsAreEven() {
        let factors = TrackingSpeed.steps.map { TrackingSpeed(step: $0).factor }
        #expect(factors.count == 7)
        #expect(factors[3] == 1)
        for (slower, faster) in zip(factors, factors.dropFirst()) {
            #expect(abs(faster / slower - 1.3) < 0.0001)
        }
    }

    @Test("A new step acts inside the same stroke, and the device keeps it [control:tracking-speed-live]")
    func newStepActsAtOnce() async throws {
        let suite = "vetro.test.tracking-speed.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
        var time = 0.0
        @MainActor func slide(to x: CGFloat) -> CGFloat {
            let before = store.cursorState.normalizedPosition.x
            time += 0.1
            _ = store.trackpadEngine.touchesMoved(
                [TrackpadTouchSample(id: 1, location: CGPoint(x: x, y: 100))],
                at: time,
                surface: store.pointerSurface(in: bounds),
                cursor: &store.cursorState
            )
            return store.cursorState.normalizedPosition.x - before
        }
        _ = store.trackpadEngine.touchesBegan(
            [TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100))], at: 0, cursor: &store.cursorState
        )
        store.setTrackingSpeed(.standard)
        let standard = slide(to: 120)
        store.setTrackingSpeed(TrackingSpeed(step: 6))
        #expect(abs(slide(to: 140) / standard - 1.69) < 0.001)
        #expect(TrackingSpeed.load(from: store.productivityConfig.toolbarDefaults) == TrackingSpeed(step: 6))
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "The device keeps its step, and a value from a different version stays in range [control:tracking-speed-saved]",
        arguments: [(6, 6), (nil, 4), (99, 7), (-1, 1)] as [(Int?, Int)]
    )
    func stepReturns(stored: Int?, step: Int) throws {
        let suite = "vetro.test.tracking-speed.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        TrackingSpeed(step: 2).save(to: defaults)
        #expect(TrackingSpeed.load(from: defaults).step == 2)
        let key = try #require(defaults.persistentDomain(forName: suite)?.keys.first)
        defaults.set(stored, forKey: key)
        #expect(TrackingSpeed.load(from: defaults).step == step)
    }

    @Test("The card is clear of the V button in each form [control:tracking-speed-card-place]", arguments: [
        CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 874, height: 402),
        CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210), CGSize(width: 466, height: 678)
    ])
    func cardIsClearOfTheButton(size: CGSize) {
        let covered: CGFloat = size.width == 466 ? 84 : 0
        for view in ScreenView.allCases {
            for isLeftHanded in [false, true] {
                for keyboardHeight in [nil, 300] as [CGFloat?] {
                    let snapshot = FoldGeometrySnapshot(
                        containerSize: size,
                        safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: covered),
                        view: view,
                        isKeyboardShown: keyboardHeight == nil,
                        isPad: min(size.width, size.height) > 700,
                        phoneKeyboardHeight: keyboardHeight,
                        isLeftHanded: isLeftHanded
                    )
                    let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
                    let button = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
                    let card = SpeedCardPlace.frame(
                        in: layout, snapshot: snapshot, buttonCenter: button, hasSentence: true
                    )
                    let half = FoldGeometryAdapter.toolButtonSize / 2
                    #expect(!card.intersects(CGRect(
                        x: button.x - half, y: button.y - half, width: 2 * half, height: 2 * half
                    )))
                    #expect(card.width >= 250 && card.width <= 420)
                    #expect(card.maxX <= size.width - covered)
                    #expect((layout.trackpadFrame ?? layout.videoFrame).contains(card))
                }
            }
        }
    }

    @Test("The card takes its own touches, and the trackpad below it stays in use [control:tracking-speed-card-input]")
    func trackpadStaysInUse() async throws {
        try await PhoneKeyboardMountedTests().withScreen(view: .split, keyboard: .mac) { screen in
            await screen.store.macToolActions.first { $0.function == .trackingSpeed }?.run()
            try await screen.wait("the card") { !$0.speedCardFrame.isEmpty }
            #expect(screen.store.canUseOnScreenKeys)
            let (card, trackpad) = (screen.frames.speedCardFrame, screen.frames.trackpadFrame)
            #expect(trackpad.contains(card))
            #expect(!(screen.view(at: CGPoint(x: card.midX, y: card.midY)) is TrackpadControlUIView))
            #expect(screen.view(at: CGPoint(x: card.midX, y: card.maxY + 20)) is TrackpadControlUIView)

            screen.store.closeSpeedCard()
            #expect(!screen.store.screenState.isSpeedCardOpen)
        }
    }
}
