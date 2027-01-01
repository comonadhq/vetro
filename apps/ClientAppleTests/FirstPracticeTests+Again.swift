import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension FirstPracticeTests {
    @Test("A bigger picture on the phone ends its step, and a zoom on the Mac does not [control:practice-bigger]")
    func biggerPictureEndsItsStep() async throws {
        let store = try await makeDisplayFocusClientFixture().store
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        await store.enqueueInputEvents([
            .contentZoom(phase: .began, magnificationDelta: 0),
            .contentZoom(phase: .changed, magnificationDelta: 0.6),
            .contentZoom(phase: .ended, magnificationDelta: 0)
        ])?.value
        #expect(store.touchAndToolbar.practice?.done.isEmpty == true)

        pinch(on: picture, to: 1.1)
        #expect(store.touchAndToolbar.practice?.done.isEmpty == true)
        store.setZoomScale(1, centeredAt: nil)
        pinch(on: picture, to: 1.3)
        #expect(store.touchAndToolbar.practice?.done == [.bigger])
        #expect(store.visibleGuideCard == .practice(.step(.click, number: 1, count: 4)))
        await store.disconnect(reason: "done")
    }

    @Test("The zoom control ends the step, but not during a block [control:practice-bigger-control]")
    func zoomControlEndsTheStep() async throws {
        let store = try await Self.connect(Defaults().values)
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.touchAndToolbar.practice = FirstPractice().finishing(.click)
        #expect(store.practicesThePicture)
        store.handleIncomingInputBlock(.screenLocked)
        #expect(!store.practicesThePicture)
        store.setZoomScale(2, centeredAt: nil)
        store.handleIncomingInputBlock(nil)
        #expect(store.visibleGuideCard == .practice(.step(.bigger, number: 2, count: 4)))

        store.setZoomScale(1, centeredAt: nil)
        #expect(store.practicesThePicture)
        store.setZoomScale(2, centeredAt: nil)
        #expect(store.visibleGuideCard == .practice(.step(.scroll, number: 3, count: 4)))
        #expect(!store.practicesThePicture)
        await store.disconnect(reason: "done")
    }

    @Test("Practice Again starts at once in a Session, else in the next one [control:practice-again]")
    func practiceAgainStartsOneMoreTime() async throws {
        let defaults = try Defaults(hasEndedPractice: true)
        let store = try await Self.connect(defaults.values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        store.openPage = .gestures
        #expect(store.visibleGuideCard == nil)
        store.practiceAgain()
        #expect(store.openPage == nil)
        #expect(store.visibleGuideCard == .practice(.step(.move, number: 1, count: 5)))
        store.closeGuideCard()
        await store.disconnect(reason: "done")

        let later = try await Self.connect(defaults.values)
        #expect(later.visibleGuideCard == nil)
        await later.disconnect(reason: "done")
        later.practiceAgain()
        #expect(later.visibleGuideCard == nil)

        let next = try await Self.connect(defaults.values)
        #expect(next.visibleGuideCard != nil)
        next.closeGuideCard()
        await next.disconnect(reason: "done")
        let last = try await Self.connect(defaults.values)
        #expect(last.visibleGuideCard == nil)
        await last.disconnect(reason: "done")
    }

    @Test("Practice Again puts the gamepad away, so its card shows [control:practice-again-gamepad]")
    func practiceAgainLeavesTheGamepad() async throws {
        let store = try await Self.connect(Defaults(hasEndedPractice: true).values)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        store.setGamepad(isOn: true)
        store.openPage = .gestures
        store.practiceAgain()
        #expect(!store.screenSetup.hasGamepad && store.openPage == nil)
        #expect(store.visibleGuideCard == .practice(.step(.move, number: 1, count: 5)))
        await store.disconnect(reason: "done")
    }

    @Test(
        "Practice Again says when it starts [control:practice-again-row]",
        arguments: [(true, "Starts now."), (false, "Starts in your next Session.")]
    )
    func rowSaysWhenItStarts(isConnected: Bool, sentence: String) async throws {
        let store = FirstRunPairingTests.makeStore(transport: CodeWatchingTransport())
        if isConnected {
            store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        }
        let text = try await recognizeRenderedLines(in: GestureGuideSheetView(store: store) {}, style: .light)
            .map(\.text).joined(separator: " ")
        #expect(text.contains("Practice Again"), "\(text)")
        #expect(text.contains(sentence), "\(text)")
    }

    private func pinch(on picture: IndirectPointerCaptureUIView, to scale: CGFloat) {
        let place = CGPoint(x: 160, y: 90)
        picture.handlePinch(state: .began, scale: 1, location: place, touchCount: 2)
        picture.handlePinch(state: .changed, scale: scale, location: place, touchCount: 2)
        picture.handlePinch(state: .ended, scale: scale, location: place, touchCount: 2)
    }
}
