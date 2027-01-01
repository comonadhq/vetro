import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension PencilTests {
    @Test("A finger beside the Pencil on the trackpad does not click the Mac [control:client-pencil-other-hand]")
    func fingerOfTheOtherHandDoesNothing() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let trackpad = TrackpadControlUIView(store: store)
        trackpad.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        trackpad.syncAccessibility()
        #expect(trackpad.accessibilityHint == String(localized: VetroFunction.pencil.sentence))

        trackpad.touchesBegan(
            [SyntheticPencil(at: CGPoint(x: 40, y: 40), force: 1)],
            with: SyntheticTouchEvent(at: 1)
        )
        #expect(store.isPencilDown)
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        picture.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1.1))
        picture.touchesEnded([thumb], with: SyntheticTouchEvent(at: 1.2))
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.isEmpty)
    }

    @Test("A finger that rests when the mode goes on leaves no old touch [control:client-pencil-old-finger]")
    func restingFingerLeavesNoTouch() async throws {
        let (phone, picture) = try await openPicture(isOn: false)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let finger = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        picture.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        #expect(picture.directTouchIdentifiers.count == 1)
        store.pencilTapped()
        picture.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.5))
        #expect(picture.directTouchIdentifiers.isEmpty)
        #expect(picture.suppressedDirectTouches.isEmpty)
    }

    @Test("The Pencil stops a zoom of a resting palm [control:client-pencil-zoom]")
    func pencilStopsAZoom() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let place = CGPoint(x: 160, y: 90)
        picture.handlePinch(state: .began, scale: 1, location: place, touchCount: 2)
        picture.handlePinch(state: .changed, scale: 1.5, location: place, touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.5)
        picture.touchesBegan([SyntheticPencil(at: place, force: 1)], with: nil)
        picture.handlePinch(state: .changed, scale: 2, location: place, touchCount: 2)
        picture.handlePinch(state: .ended, scale: 2, location: place, touchCount: 2)
        #expect(store.cursorState.zoomScale == 1.5)
    }

    @Test("A message about the Simulator does not cut a stroke [control:client-pencil-other-message]")
    func otherMessageKeepsTheStroke() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: nil)
        try await phone.transport.enqueueInbound(.control(.device(.simulatorState(.ready))))
        try await waitForClientCondition(label: "the Simulator") { store.simulatorState == .ready }
        picture.touchesEnded([pencil], with: nil)
        try await waitForClientCondition(label: "the Pencil goes away") {
            await inputs(of: phone).last == .leave
        }
        #expect(await inputs(of: phone) == [.down([sample(0.25, 0.25)]), .up([sample(0.25, 0.25)]), .leave])
    }

    @Test("After typing, a stroke brings the picture back down [control:client-pencil-typing]")
    func strokeBringsThePictureBack() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.screenState.pictureReturnDelay = .zero
        store.screenState.typingView = .typing
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: nil)
        #expect(store.screenState.typingView == .touchedAfterTyping)
        picture.touchesEnded([pencil], with: nil)
        try await waitForClientCondition(label: "the picture comes back") { store.screenState.typingView == .idle }
    }

    @Test("A Pencil on the picture gets one offer to draw [control:client-pencil-offer]")
    func pencilGetsOneOffer() async throws {
        let (phone, picture) = try await openPicture(isOn: false)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        endPractice(on: store)
        tap(SyntheticDirectTouch(location: CGPoint(x: 80, y: 90)), on: picture)
        #expect(!offersToDraw(store))

        tap(SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1), on: picture)
        #expect(offersToDraw(store))
        #expect(store.pictureTool == nil)
        store.endMessages(store.openMessages.filter(\.endsByItself).map(\.id))
        #expect(!offersToDraw(store))
        tap(SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1), on: picture)
        #expect(!offersToDraw(store))

        store.forgetPencilOffer()
        tap(SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1), on: picture)
        #expect(offersToDraw(store))
        store.acceptPencilOffer()
        #expect(store.pictureTool == .pencil)
        #expect(!offersToDraw(store))
    }

    @Test(
        "The offer to draw stays away when it cannot help [control:client-pencil-offer-quiet]",
        arguments: NoOffer.allCases
    )
    private func offerStaysAway(reason: NoOffer) async throws {
        let features = reason == .olderMac ? ProtocolFeatureSet.v1Baseline.subtracting(.pencil) : .v1Baseline
        let (phone, _) = try await openPicture(isOn: false, features: features)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        endPractice(on: store)
        switch reason {
        case .olderMac: break
        case .viewOnly:
            try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
            try await waitForClientCondition(label: "View-Only") { !store.isEffectiveInputEnabled }
        case .lockedMac: store.handleIncomingInputBlock(.screenLocked)
        case .gamepad: store.setGamepad(isOn: true)
        case .practice: store.touchAndToolbar.practice = FirstPractice()
        case .usedBefore: store.touchAndToolbar.shownHints = [.mode(.pencil)]
        }

        _ = store.startTouch(SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1), on: .picture)

        #expect(!offersToDraw(store))
        #expect(!store.productivity.deviceTouches.hasOfferedPencil)
    }

    private func endPractice(on store: WorkspaceStore) {
        store.touchAndToolbar.hasEndedPractice = true
        store.touchAndToolbar.practice = nil
    }

    private func offersToDraw(_ store: WorkspaceStore) -> Bool {
        store.openMessages.contains { $0.id.kind == .pencilOffer }
    }

    private func tap(_ touch: UITouch, on picture: IndirectPointerCaptureUIView) {
        picture.touchesBegan([touch], with: SyntheticTouchEvent(at: 1))
        picture.touchesEnded([touch], with: SyntheticTouchEvent(at: 1.1))
    }
}

private enum NoOffer: CaseIterable {
    case olderMac, viewOnly, lockedMac, gamepad, practice, usedBefore
}
