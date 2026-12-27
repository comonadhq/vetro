import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("A Mouse on the Mac Picture", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MouseButtonTests {
    private static let place = CGPoint(x: 80, y: 90)

    @Test(
        "Each button of the system gives its own Mac button, and an unknown one gives none [control:client-mouse-mask]"
    )
    func maskGivesTheButtons() {
        for (number, button) in [(1, MouseButton.left), (2, .right), (3, .middle), (4, .back), (5, .forward)] {
            let mask = UIEvent.ButtonMask.button(number).rawValue
            #expect(PhysicalPointerClassifier.buttons(fromRawMask: mask, defaultToPrimary: true) == [button])
        }
        let sixth = UIEvent.ButtonMask.button(6).rawValue
        #expect(PhysicalPointerClassifier.buttons(fromRawMask: sixth, defaultToPrimary: true).isEmpty)
        #expect(PhysicalPointerClassifier.buttons(fromRawMask: sixth | 1, defaultToPrimary: true) == [.left])
        #expect(PhysicalPointerClassifier.buttons(fromRawMask: 0, defaultToPrimary: true) == [.left])
        #expect(PhysicalPointerClassifier.buttons(fromRawMask: 0, defaultToPrimary: false).isEmpty)
    }

    @Test(
        "The side buttons reach a Mac that knows them, on the picture and on the trackpad [control:client-mouse-side]"
    )
    func sideButtonsReachTheMac() async throws {
        let sent = try await buttonsSent(to: .v1Baseline)
        #expect(sent == [
            "left down", "back down", "back up", "left up", "forward down", "forward up",
            "left down", "back down", "back up", "left up", "forward down", "forward up"
        ])
    }

    @Test("An older Mac gets only the three known buttons [control:client-mouse-older]")
    func olderMacGetsTheKnownButtons() async throws {
        let sent = try await buttonsSent(to: .v1Baseline.subtracting(.mouseSideButtons))
        #expect(sent == ["left down", "left up", "left down", "left up"])
    }

    @Test(
        "A move with no button moves the Predicted Cursor first, and then the Mac [control:client-mouse-hover]"
    )
    func hoverMovesThePointer() async throws {
        for isEnabled in [true, false] {
            let fixture = try await makeDisplayFocusClientFixture(inputEnabled: isEnabled)
            defer { Task { await fixture.store.disconnect(reason: "test complete") } }
            let picture = IndirectPointerCaptureUIView(store: fixture.store, isRelativeTrackpadModeActive: false)
            picture.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

            picture.hoverChanged(.changed, at: Self.place, isPencil: false)
            let beforeTheMac = fixture.store.cursorState.normalizedPosition
            await fixture.store.sendQueueTail?.value

            #expect(beforeTheMac == CGPoint(x: 0.25, y: 0.5))
            #expect(await fixture.transport.sentSurfaceInputs.map(\.event)
                == (isEnabled ? [.pointerMove(normalizedX: 0.25, normalizedY: 0.5)] : []))
        }
    }

    @Test("The pointer of iPadOS goes away only over a picture with the arrow of Vetro [control:client-one-pointer]")
    func onePointerShows() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        try await waitForClientCondition(label: "the first picture") {
            fixture.store.videoRenderer.videoSize.width > 0
        }
        let picture = IndirectPointerCaptureUIView(store: fixture.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        let area = CGRect(x: 0, y: 30, width: 320, height: 180)
        let hiddenArea = { (place: CGPoint) in
            picture.pointerInteraction(
                picture.pointerInteraction,
                regionFor: SyntheticPointerRequest(at: place),
                defaultRegion: UIPointerRegion(rect: .zero)
            )?.rect
        }

        #expect(hiddenArea(CGPoint(x: 100, y: 100)) == nil)
        picture.showsOwnArrow = true
        #expect(hiddenArea(CGPoint(x: 100, y: 100)) == area)
        #expect(hiddenArea(CGPoint(x: 100, y: 10)) == nil)
        #expect(picture.interactions.contains { $0 === picture.pointerInteraction })
    }

    private func buttonsSent(to features: ProtocolFeatureSet) async throws -> [String] {
        let fixture = try await makeDisplayFocusClientFixture(features: features)
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        let picture = IndirectPointerCaptureUIView(store: fixture.store, isRelativeTrackpadModeActive: false)
        let trackpad = TrackpadControlUIView(store: fixture.store)
        for view in [picture, trackpad] {
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
            for masks in [[1, 1 | 8, 1], [16]] {
                let touch = SyntheticIndirectTouch(location: Self.place)
                view.touchesBegan([touch], with: SyntheticMouseEvent(mask: masks[0]))
                for mask in masks.dropFirst() {
                    view.touchesMoved([touch], with: SyntheticMouseEvent(mask: mask))
                }
                view.touchesEnded([touch], with: SyntheticMouseEvent(mask: 0))
            }
        }
        await fixture.store.sendQueueTail?.value
        #expect(fixture.store.lastErrorMessage == nil)
        return await fixture.transport.sentSurfaceInputs.compactMap { input in
            guard case let .pointerButton(button, isDown, _, _) = input.event else {
                return nil
            }
            return "\(button) \(isDown ? "down" : "up")"
        }
    }
}

private final class SyntheticPointerRequest: UIPointerRegionRequest {
    private let place: CGPoint

    init(at place: CGPoint) {
        self.place = place
        super.init()
    }

    override var location: CGPoint {
        place
    }
}

private final class SyntheticMouseEvent: UIEvent {
    private let mask: Int

    init(mask: Int) {
        self.mask = mask
        super.init()
    }

    override var buttonMask: UIEvent.ButtonMask {
        UIEvent.ButtonMask(rawValue: mask)
    }

    override var allTouches: Set<UITouch>? {
        nil
    }
}
