import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Pointer speed and the edge of the trackpad", .serialized)
struct PointerSpeedTests {
    private static let picture = CGSize(width: 400, height: 250)

    private func path(
        _ points: [CGPoint],
        frameSeconds: TimeInterval,
        bounds: CGRect,
        cursor: inout PredictedCursorState
    ) -> [CGPoint] {
        var engine = TrackpadGestureEngine()
        let surface = PointerSurface(bounds: bounds, pictureSize: Self.picture)
        _ = engine.touchesBegan([TrackpadTouchSample(id: 1, location: points[0])], at: 0, cursor: &cursor)
        return points.dropFirst().enumerated().map { index, point in
            _ = engine.touchesMoved(
                [TrackpadTouchSample(id: 1, location: point)],
                at: Double(index + 1) * frameSeconds,
                surface: surface,
                cursor: &cursor
            )
            return cursor.normalizedPosition
        }
    }

    @Test(
        "A slow finger moves 0.6 picture points for each point, and a fast finger 2.4 [control:pointer-speed-curve]",
        arguments: [(1.0, 0.6), (0.0625, 1.5), (0.02, 2.4)]
    )
    func speedCurve(frameSeconds: TimeInterval, gain: CGFloat) {
        var cursor = PredictedCursorState()
        let moved = path(
            [CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 100)],
            frameSeconds: frameSeconds,
            bounds: CGRect(x: 0, y: 0, width: 400, height: 200),
            cursor: &cursor
        )
        #expect(abs(moved[0].x - (0.5 + 20 * gain / 400)) < 0.0001)
        #expect(moved[0].y == 0.5)
    }

    @Test("A cancelled finger that still moves does not change the speed of the next finger")
    func cancelledFingerDoesNotChangeTheSpeed() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = PointerSurface(bounds: CGRect(x: 0, y: 0, width: 400, height: 200), pictureSize: Self.picture)
        let sample = { (id: Int, x: CGFloat) in [TrackpadTouchSample(id: id, location: CGPoint(x: x, y: 100))] }
        _ = engine.touchesBegan(sample(1, 50), at: 0, cursor: &cursor)
        _ = engine.cancelActiveTouches(cursor: &cursor)
        _ = engine.touchesBegan(sample(2, 100), at: 1, cursor: &cursor)
        _ = engine.touchesMoved(sample(1, 60), at: 1.99, surface: surface, cursor: &cursor)
        _ = engine.touchesMoved(sample(2, 120), at: 2, surface: surface, cursor: &cursor)
        #expect(abs(cursor.normalizedPosition.x - (0.5 + 12.0 / 400)) < 0.0001)
    }

    @Test("A finger that rests on the other surface does not change the drag speed [control:pointer-speed-own-finger]")
    func restingFingerDoesNotChangeTheDragSpeed() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = PointerSurface(bounds: CGRect(x: 0, y: 0, width: 400, height: 200), pictureSize: Self.picture)
        let sample = { (id: Int, x: CGFloat) in [TrackpadTouchSample(id: id, location: CGPoint(x: x, y: 100))] }
        _ = engine.touchesBegan(sample(1, 50), at: 0, cursor: &cursor)
        #expect(engine.evaluateHoldTimer(at: 1, cursor: &cursor).haptic == .dragCueArmed)
        _ = engine.touchesBegan(sample(2, 100), at: 2, cursor: &cursor)
        _ = engine.touchesMoved(sample(2, 120), at: 3, surface: surface, cursor: &cursor)
        #expect(engine.isDragging)
        let start = cursor.normalizedPosition.x
        _ = engine.touchesMoved(sample(1, 50.1), at: 4, surface: surface, cursor: &cursor)
        _ = engine.touchesMoved(sample(2, 140), at: 4, surface: surface, cursor: &cursor)
        #expect(abs(cursor.normalizedPosition.x - start - 12.0 / 400) < 0.0001)
    }

    @Test("One finger path gives one pointer path on each surface shape [control:pointer-speed-one-path]")
    func onePathForEachSurface() {
        let points = [CGPoint(x: 100, y: 60), CGPoint(x: 120, y: 80), CGPoint(x: 126, y: 86)]
        let paths = [CGSize(width: 402, height: 201), CGSize(width: 460, height: 310), CGSize(width: 1210, height: 834)]
            .map { size in
                var cursor = PredictedCursorState()
                return path(points, frameSeconds: 0.05, bounds: CGRect(origin: .zero, size: size), cursor: &cursor)
            }
        #expect(paths[0] == paths[1])
        #expect(paths[0] == paths[2])
        let travel = CGPoint(x: (paths[0][1].x - 0.5) * 400, y: (paths[0][1].y - 0.5) * 250)
        #expect(travel.x > 20)
        #expect(abs(travel.x - travel.y) < 0.0001)
    }

    @Test("A larger picture moves the pointer the same distance on the screen [control:pointer-speed-zoom]")
    func zoomKeepsTheSpeedOnTheScreen() {
        var cursor = PredictedCursorState(zoomScale: 4)
        let moved = path(
            [CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 100)],
            frameSeconds: 1,
            bounds: CGRect(x: 0, y: 0, width: 400, height: 200),
            cursor: &cursor
        )
        #expect(abs(moved[0].x - (0.5 + 12.0 / 1600)) < 0.0001)
    }

    @Test(
        "The pointer stops when the finger leaves the trackpad, with no jump back [control:pointer-stops-at-edge]"
    )
    func pointerStopsAtTheEdge() {
        var cursor = PredictedCursorState()
        let moved = path(
            [40, 20, -30, -90, 10, 30].map { CGPoint(x: 100, y: $0) },
            frameSeconds: 1,
            bounds: CGRect(x: 0, y: 0, width: 400, height: 200),
            cursor: &cursor
        )
        let heights = moved.map { ($0.y * 250).rounded() }
        #expect(heights[0] < 125)
        #expect(heights[1] == heights[0])
        #expect(heights[2] == heights[0])
        #expect(heights[3] == heights[0])
        #expect(heights[4] == heights[0] + 12)
        #expect(cursor.normalizedPosition.x == 0.5)
    }

    @Test("A short touch of a second finger does not stop the pointer [control:pointer-survives-second-touch]")
    func secondTouchDoesNotStopThePointer() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = PointerSurface(width: 400, height: 200)
        let move: (CGFloat, TimeInterval) -> [InputEvent] = { x, time in
            engine.touchesMoved(
                [TrackpadTouchSample(id: 1, location: CGPoint(x: x, y: 100))],
                at: time,
                surface: surface,
                cursor: &cursor
            ).events
        }
        _ = engine.touchesBegan([TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100))], at: 0, cursor: &cursor)
        #expect(move(120, 0.1).count == 1)
        let second = [TrackpadTouchSample(id: 2, location: CGPoint(x: 300, y: 100))]
        _ = engine.touchesBegan(second, at: 0.2, cursor: &cursor)
        #expect(engine.touchesEnded(second, at: 0.25, cursor: &cursor).events.isEmpty)
        _ = move(140, 0.3)
        #expect(move(160, 0.4).count == 1)

        _ = engine.touchesBegan(second, at: 0.5, cursor: &cursor)
        _ = move(180, 0.6)
        _ = engine.touchesEnded(second, at: 0.7, cursor: &cursor)
        #expect(move(200, 0.8).count == 1)
    }

    @Test("A finger on the picture and a finger on the trackpad are two fingers [control:pointer-one-finger-counter]")
    func pictureAndTrackpadCountFingersTogether() async throws {
        let (store, transport) = try await FullScreenTrackpadModeTests().makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        let pictureView = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        pictureView.frame = CGRect(x: 0, y: 0, width: 400, height: 250)
        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 400, height: 200)

        let onPicture = SyntheticDirectTouch(location: CGPoint(x: 40, y: 40))
        let onTrackpad = SyntheticDirectTouch(location: CGPoint(x: 360, y: 160))
        pictureView.touchesBegan([onPicture], with: SyntheticTouchEvent(at: 1.0))
        trackpadView.touchesBegan([onTrackpad], with: SyntheticTouchEvent(at: 1.05))
        #expect(store.trackpadEngine.activeTouches.count == 2)
        onPicture.location = CGPoint(x: 41, y: 40)
        pictureView.touchesMoved([onPicture], with: SyntheticTouchEvent(at: 1.1))
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents.isEmpty)
        #expect(store.cursorState.normalizedPosition == CGPoint(x: 0.5, y: 0.5))
    }
}
