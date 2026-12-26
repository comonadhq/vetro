import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("A palm that rests on the controls", .timeLimit(.minutes(1)))
@MainActor
struct PalmOnControlsTests {
    @Test(
        "A palm presses no control and no message, and VoiceOver presses each one [control:client-touch-cards]",
        arguments: [true, false]
    )
    func palmChangesNothing(isPalm: Bool) async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline).store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.productivity.devices.pictureTool = .pencil
        let watch = ControlTouchWatch(store: store)
        if isPalm {
            store.pencilHovers(isNear: true, on: .picture)
            watch.touchesBegan([SyntheticDirectTouch(location: .zero)], with: SyntheticTouchEvent(at: 1))
        }
        #expect(store.isPalmOnControls == isPalm)
        let (speed, keyboard) = (store.trackingSpeed.step, store.screenSetup.keyboard)
        let nextSpeed = speed == 7 ? 1 : 7
        let nextKeyboard: KeyboardKind = keyboard == .mac ? .phone : .mac
        store.openSpeedCard()

        let card = TrackingSpeedCard(store: store, hasSentence: false)
        card.move(to: Double(nextSpeed))
        card.close()
        store.swapKeyboard(to: nextKeyboard)
        let isShown = store.shownKeyboard != nil
        store.moveKeyboard(isShown: !isShown)
        #expect(store.trackingSpeed.step == (isPalm ? speed : nextSpeed))
        #expect(store.screenState.isSpeedCardOpen == isPalm)
        #expect(store.screenSetup.keyboard == (isPalm ? keyboard : nextKeyboard))
        #expect((store.shownKeyboard != nil) == (isPalm ? isShown : !isShown))
        var answers = 0
        store.runUnlessPalm { answers += 1 }
        #expect(answers == (isPalm ? 0 : 1))
        watch.reset()
    }
}
