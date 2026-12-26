import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension ThumbRestSessionTests {
    @Test(
        "A late second thumb ends the ring of the first one, and the Mac gets nothing [control:thumb-rest-late]",
        arguments: [0.4, 0.6]
    )
    func lateThumbEndsTheRing(seconds: TimeInterval) async throws {
        try await withScreen(model: .touch, surface: .picture) { screen in
            #expect(screen.store.pictureTouchRules == .content)
            let thumbs = screen.land(apart: seconds)
            #expect(screen.store.shownPictureHold == nil)
            #expect(screen.store.thumbRest.rings.isEmpty)
            screen.lift([thumbs[1]], after: 0.05)
            screen.lift([thumbs[0]], after: seconds + 0.1)
            #expect(await screen.sent().isEmpty)
            #expect(!screen.store.screenSetup.isKeyboardShown)
        }
    }

    @Test("One hold belongs to one engine, the ring or the drag lock [control:content-one-hold]")
    func oneHoldBelongsToOneEngine() async throws {
        for (model, surface) in [
            (ScreenModel.touch, ScreenSurface.picture), (.pointer, .picture), (.touch, .trackpad), (.pointer, .trackpad)
        ] {
            try await withScreen(model: model, surface: surface) { screen in
                let store = screen.store
                let isOfThePicture = model == .touch && surface == .picture
                let finger = screen.landOne()
                #expect(store.pictureTouchEngine.activeTouches.count == (isOfThePicture ? 1 : 0))
                #expect(store.trackpadEngine.activeTouches.count == (isOfThePicture ? 0 : 1))
                store.advancePictureTouch(to: finger.timestamp + 2)
                #expect((store.shownPictureHold != nil) == isOfThePicture)
                #expect(!isOfThePicture || store.trackpadEngine.buttonHold == .none)
                screen.cancel([finger])
                #expect(store.shownPictureHold == nil)
            }
        }
    }

    @Test("A ring never presses while the trackpad holds a locked item [control:content-locked-item]")
    func ringRespectsALockedItem() async throws {
        try await withScreen(model: .touch, surface: .picture) { screen in
            let store = screen.store
            let finger = screen.landOne()
            store.advancePictureTouch(to: finger.timestamp + 0.5)
            #expect(store.isLeftButtonFree)
            store.trackpadEngine.buttonHold = .locked
            #expect(!store.isLeftButtonFree)
            screen.move([finger], by: CGPoint(x: 60, y: 0))
            #expect(await screen.sent().isEmpty)
            store.trackpadEngine.buttonHold = .none
            screen.cancel([finger])
        }
    }

    @Test("The first engine that presses owns the left button [control:content-one-button]")
    func firstPressOwnsTheButton() async throws {
        try await withScreen(model: .touch, surface: .picture) { screen in
            let store = screen.store
            let finger = screen.landOne()
            store.advancePictureTouch(to: finger.timestamp + 0.5)
            #expect(store.trackpadEngine.lockDrag(cursor: &store.cursorState).haptic == .dragLocked)
            screen.move([finger], by: CGPoint(x: 60, y: 0))
            #expect(store.trackpadEngine.buttonHold == .none)
            #expect(store.trackpadEngine.lockDrag(cursor: &store.cursorState) == .empty)
            #expect(store.trackpadEngine.pressButton(cursor: &store.cursorState) == .empty)
            #expect(await screen.buttons() == [true])
            screen.lift([finger], after: 1)
            #expect(await screen.buttons() == [true, false])
            #expect(store.trackpadEngine.lockDrag(cursor: &store.cursorState).haptic == .dragLocked)
            store.dropLockedItem()
        }
    }

    @Test("A rest keeps its touches when the keys change the place of the picture [control:thumb-rest-new-place]")
    func restSurvivesANewPlace() async throws {
        var scrolls: [[InputEvent]] = []
        for changesPlace in [false, true] {
            try await withScreen(model: .touch, surface: .picture) { screen in
                let thumbs = screen.land()
                #expect(await screen.becomes(true))
                let frame = screen.view.frame
                if changesPlace {
                    screen.place(CGRect(x: 0, y: 24, width: frame.width, height: frame.height - 120))
                }
                screen.move(thumbs, by: CGPoint(x: 0, y: -20))
                #expect(!screen.store.screenSetup.isKeyboardShown)
                screen.place(frame)
                for _ in 0 ..< 3 {
                    screen.move(thumbs, by: CGPoint(x: 0, y: -14))
                }
                await scrolls.append(screen.sent().filter { if case .scroll = $0 { true } else { false } })
                screen.lift(thumbs, after: 1)
            }
        }
        #expect(scrolls[0].count > 1)
        #expect(scrolls[0] == scrolls[1])
    }

    @Test("A third finger clicks nothing while two thumbs rest [control:thumb-rest-third-finger]")
    func thirdFingerClicksNothing() async throws {
        try await withScreen(model: .touch, surface: .picture) { screen in
            let thumbs = screen.land()
            #expect(await screen.becomes(true))
            let frame = screen.view.frame
            screen.place(CGRect(x: 0, y: 24, width: frame.width, height: frame.height - 120))
            screen.lift([screen.landOne()], after: 0.1)
            screen.lift(thumbs, after: 1)
            #expect(await screen.sent().isEmpty)
        }
    }
}
