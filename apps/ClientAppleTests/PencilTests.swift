import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("Draw With Pencil on the iPad", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct PencilTests {
    @Test("A stroke goes to the Mac at the first touch, with pressure and tilt [control:client-pencil-stroke]")
    func strokeGoesWithPressure() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: nil)
        pencil.place = CGPoint(x: 160, y: 90)
        pencil.push = 2
        picture.touchesMoved([pencil], with: nil)
        picture.touchesEnded([pencil], with: nil)
        try await waitForClientCondition(label: "the Pencil goes away") {
            await inputs(of: phone).last == .leave
        }

        let sent = await inputs(of: phone)
        #expect(sent == [
            .down([sample(0.25, 0.25)]), .move([sample(0.5, 0.5)]), .up([sample(0.5, 0.5)]), .leave
        ])
        #expect(await phone.transport.sentSurfaceInputs.count == 4)
    }

    @Test("With the mode on, each finger and palm sends 0 messages, also on the trackpad [control:client-pencil-palm]")
    func palmSendsNothing() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let trackpad = TrackpadControlUIView(store: store)
        trackpad.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        for view in [picture, trackpad] {
            for count in 1 ... 5 {
                let palm = (0 ..< count).map { SyntheticDirectTouch(location: CGPoint(x: 40 * $0 + 20, y: 60)) }
                for touch in palm {
                    view.touchesBegan([touch], with: SyntheticTouchEvent(at: 1))
                }
                palm.forEach { $0.location.y += 60 }
                view.touchesMoved(Set(palm), with: SyntheticTouchEvent(at: 1.1))
                view.touchesEnded(Set(palm), with: SyntheticTouchEvent(at: 1.2))
            }
        }
        trackpad.handleContentPinch(state: .began, scale: 1)
        trackpad.handleContentPinch(state: .changed, scale: 1.6)
        trackpad.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.isEmpty)
        #expect(!picture.shouldBlockPinch(touchCount: 2))

        picture.touchesBegan([SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)], with: nil)
        #expect(picture.shouldBlockPinch(touchCount: 2))
    }

    @Test("With the mode off, the Pencil is a finger [control:client-pencil-off]")
    func pencilIsAFinger() async throws {
        let (phone, picture) = try await openPicture(isOn: false)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: SyntheticTouchEvent(at: 1))
        picture.pencilHovers(.changed, at: CGPoint(x: 10, y: 10), altitude: 1, azimuth: 0)
        picture.touchesEnded([pencil], with: SyntheticTouchEvent(at: 1.1))
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.map(\.event) == [
            .pointerMove(normalizedX: 0.25, normalizedY: 0.5),
            .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.5),
            .pointerButton(button: .left, isDown: false, normalizedX: 0.25, normalizedY: 0.5)
        ])
    }

    @Test(
        "Each end lifts the Pencil one time and takes it away [control:client-pencil-release]",
        arguments: End.allCases
    )
    private func eachEndLiftsThePencil(end: End) async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: nil)
        await store.sendQueueTail?.value
        switch end {
        case .badge: store.endPencil()
        case .sheet: await store.setModalPresented(true)
        case .viewOnly:
            try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
            try await waitForClientCondition(label: "View-Only") { !store.isEffectiveInputEnabled }
        case .cancelled: picture.touchesCancelled([pencil], with: nil)
        case .disconnect: await store.disconnect(reason: "test complete")
        }
        picture.touchesMoved([pencil], with: nil)
        picture.touchesEnded([pencil], with: nil)
        try await waitForClientCondition(label: "the Pencil goes away") {
            await inputs(of: phone).last == .leave
        }
        let sent = await inputs(of: phone)
        #expect(sent == [.down([sample(0.25, 0.25)]), .cancel, .leave])
        await store.disconnect(reason: "test complete")
    }

    @Test("A double tap changes the mode, but not during a stroke or with an older Mac [control:client-pencil-tap]")
    func doubleTapChangesTheMode() async throws {
        let (phone, picture) = try await openPicture(isOn: false)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.pencilTapped()
        #expect(store.drawsWithPencil)
        #expect(PictureToolPreference.load(from: store.productivityConfig.toolbarDefaults) == .pencil)
        picture.touchesBegan([SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)], with: nil)
        store.pencilTapped()
        #expect(store.drawsWithPencil)

        let (older, _) = try await openPicture(isOn: false, features: .v1Baseline.subtracting(.pencil))
        defer { Task { await older.store.disconnect(reason: "test complete") } }
        older.store.pencilTapped()
        #expect(!older.store.wantsPencil)
    }

    @Test("A hover shows the pen on the Mac, and none comes during a stroke [control:client-pencil-hover]")
    func hoverShowsThePen() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let far = CGPoint(x: 240, y: 90)
        picture.pencilHovers(.changed, at: far, altitude: .pi / 2, azimuth: 0)
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 90), force: 1)
        picture.touchesBegan([pencil], with: nil)
        picture.pencilHovers(.changed, at: far, altitude: .pi / 2, azimuth: 0)
        picture.touchesEnded([pencil], with: nil)
        picture.pencilHovers(.ended, at: far, altitude: .pi / 2, azimuth: 0)
        try await waitForClientCondition(label: "the Pencil goes away") {
            await inputs(of: phone).last == .leave
        }
        #expect(await inputs(of: phone) == [
            .hover(sample(0.75, 0)), .down([sample(0.25, 0.25)]), .up([sample(0.25, 0.25)]), .leave
        ])
        #expect(store.screenState.pencilSurface == nil)
    }

    @Test("A stroke that starts beside the picture draws nothing [control:client-pencil-beside]")
    func strokeBesideThePictureDrawsNothing() async throws {
        let (phone, picture) = try await openPicture(isOn: true)
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await waitForClientCondition(label: "the first picture") { store.videoRenderer.videoSize.width > 0 }
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
        let pencil = SyntheticPencil(at: CGPoint(x: 80, y: 10), force: 1)
        picture.touchesBegan([pencil], with: nil)
        pencil.place = CGPoint(x: 80, y: 150)
        picture.touchesMoved([pencil], with: nil)
        picture.touchesEnded([pencil], with: nil)
        await store.sendQueueTail?.value
        #expect(await phone.transport.sentSurfaceInputs.isEmpty)
    }

    func openPicture(
        isOn: Bool,
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> (DisplayFocusClientFixture, IndirectPointerCaptureUIView) {
        let defaults = try #require(UserDefaults(suiteName: "vetro.pencil.\(UUID().uuidString)"))
        PictureToolPreference.save(isOn ? .pencil : nil, to: defaults)
        let phone = try await makeDisplayFocusClientFixture(
            features: features,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        let picture = IndirectPointerCaptureUIView(store: phone.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        return (phone, picture)
    }

    func inputs(of phone: DisplayFocusClientFixture) async -> [PencilInput] {
        await phone.transport.sentSurfaceInputs.compactMap { input in
            if case let .device(.pencil(pencil)) = input.event { pencil } else { nil }
        }
    }

    func sample(_ x: Float, _ pressure: Double) -> PencilSample {
        PencilSample(
            point: TouchPoint(x: x, y: 0.5),
            pressure: pressure,
            altitudeAngle: .pi / 2,
            azimuthAngle: 0
        )
    }
}

private enum End: CaseIterable {
    case badge
    case sheet
    case viewOnly
    case cancelled
    case disconnect
}

final class SyntheticPencil: UITouch {
    var place: CGPoint
    var push: CGFloat

    init(at place: CGPoint, force: CGFloat) {
        self.place = place
        push = force
        super.init()
    }

    override var type: UITouch.TouchType {
        .pencil
    }

    override var force: CGFloat {
        push
    }

    override var maximumPossibleForce: CGFloat {
        4
    }

    override var altitudeAngle: CGFloat {
        .pi / 2
    }

    override func azimuthAngle(in _: UIView?) -> CGFloat {
        0
    }

    override func location(in _: UIView?) -> CGPoint {
        place
    }

    override func preciseLocation(in _: UIView?) -> CGPoint {
        place
    }
}
