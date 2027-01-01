import CoreGraphics
import Testing
@testable import VetroClient

@Suite("A zoomed picture fills its region")
struct PictureRoomTests {
    struct Place: Sendable {
        let video: CGSize
        let region: CGSize
        let zoom: CGFloat

        static let all = [
            CGSize(width: 1600, height: 1000),
            CGSize(width: 1600, height: 1200),
            CGSize(width: 540, height: 1000)
        ].flatMap { video in
            [
                CGSize(width: 402, height: 251),
                CGSize(width: 402, height: 332),
                CGSize(width: 402, height: 874),
                CGSize(width: 874, height: 402),
                CGSize(width: 1210, height: 500)
            ].flatMap { region in
                [1, 1.2, 2, 3.7, 8].map { Self(video: video, region: region, zoom: $0) }
            }
        }

        func cursor(around center: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> PredictedCursorState {
            var cursor = PredictedCursorState()
            cursor.fillRegion(region, videoSize: video)
            cursor.setZoomScale(zoom, centeredAt: center)
            return cursor
        }

        func shown(_ cursor: PredictedCursorState) -> CGRect {
            cursor.shownPictureRect(videoSize: video, in: region)
        }

        func drawn(_ point: CGPoint, with cursor: PredictedCursorState) -> CGPoint {
            let picture = cursor.pictureSize(videoSize: video, in: region)
            let shown = shown(cursor)
            return CGPoint(
                x: shown.minX + (point.x - cursor.viewportOffset.x) * picture.width,
                y: shown.minY + (point.y - cursor.viewportOffset.y) * picture.height
            )
        }
    }

    private static let centers = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 1), CGPoint(x: 0.9, y: 0.2)]
    private static let steps = [0, 0.25, 0.5, 0.8, 1] as [CGFloat]

    private func isNear(_ first: CGPoint, _ second: CGPoint, by distance: CGFloat) -> Bool {
        abs(first.x - second.x) < distance && abs(first.y - second.y) < distance
    }

    @Test(
        "The picture takes all the room that its zoom needs and leaves no gap [control:picture-fills-region]",
        arguments: Place.all
    )
    func pictureFillsTheRegion(place: Place) {
        for center in Self.centers {
            let cursor = place.cursor(around: center)
            let fitted = PredictedCursorState.fittedVideoRect(videoSize: place.video, in: place.region)
            let picture = cursor.pictureSize(videoSize: place.video, in: place.region)
            let shown = place.shown(cursor)
            #expect(abs(picture.width / picture.height - fitted.width / fitted.height) < 0.001)
            #expect(abs(shown.width - min(place.region.width, picture.width)) < 0.01)
            #expect(abs(shown.height - min(place.region.height, picture.height)) < 0.01)
            #expect(abs(shown.midX - place.region.width / 2) < 0.01)
            #expect(abs(shown.midY - place.region.height / 2) < 0.01)
            let first = place.drawn(.zero, with: cursor)
            let last = place.drawn(CGPoint(x: 1, y: 1), with: cursor)
            #expect(first.x <= shown.minX + 0.01 && first.y <= shown.minY + 0.01)
            #expect(last.x >= shown.maxX - 0.01 && last.y >= shown.maxY - 0.01)
            if place.zoom == 1 {
                #expect(shown == fitted)
                #expect(cursor.viewportOffset == .zero)
            }
        }
    }

    @Test(
        "A touch and the arrow name the Mac point that is drawn there [control:picture-point-round-trip]",
        arguments: Place.all
    )
    func pointsGoRound(place: Place) {
        for center in Self.centers {
            for lift in [0, 90] as [CGFloat] {
                var cursor = place.cursor(around: center)
                cursor.movePicture(toLift: lift)
                let shown = place.shown(cursor)
                for x in Self.steps {
                    for y in Self.steps {
                        let touch = CGPoint(x: shown.minX + x * shown.width, y: shown.minY + y * shown.height)
                        let point = cursor.normalizedPoint(for: touch, in: place.region, videoSize: place.video)
                        #expect(isNear(place.drawn(point, with: cursor), touch, by: 0.01), "\(touch) \(point)")
                        cursor.applyAbsolutePosition(normalizedX: point.x, normalizedY: point.y, isFromMouse: false)
                        #expect(cursor.isCursorVisibleInViewport)
                        let arrow = cursor.cursorPoint(in: place.region, videoSize: place.video)
                        #expect(isNear(arrow, touch, by: 0.01), "\(touch) \(arrow)")
                        let frame = cursor.containerRect(
                            of: CGRect(origin: point, size: .zero),
                            in: place.region,
                            videoSize: place.video
                        )
                        #expect(isNear(frame.origin, touch, by: 0.01), "\(touch) \(frame)")
                    }
                }
            }
        }
    }

    @Test(
        "A pinch keeps the Mac point between the fingers in a full region [control:picture-pinch-point]",
        arguments: Place.all
    )
    func pinchKeepsThePoint(place: Place) {
        for center in Self.centers where place.zoom > 1 {
            var cursor = place.cursor(around: center)
            let fingers = CGPoint(x: place.region.width * 0.45, y: place.region.height * 0.55)
            guard place.shown(cursor).contains(fingers) else {
                continue
            }
            let picture = cursor.pictureSize(videoSize: place.video, in: place.region)
            let point = cursor.normalizedPoint(for: fingers, in: place.region, videoSize: place.video)
            cursor.setZoomScale(
                min(8, place.zoom * 1.5),
                anchoringHostPoint: point,
                at: fingers,
                in: place.region,
                videoSize: place.video
            )
            let next = cursor.normalizedPoint(for: fingers, in: place.region, videoSize: place.video)
            #expect(isNear(place.drawn(next, with: cursor), fingers, by: 0.01))
            let isWide = picture.width >= place.region.width - 0.01
            let isHigh = picture.height >= place.region.height - 0.01
            #expect(!isWide || abs(next.x - point.x) < 0.001, "\(point) \(next)")
            #expect(!isHigh || abs(next.y - point.y) < 0.001, "\(point) \(next)")
        }
    }

    @Test("A region that grows shows more below and moves nothing [control:picture-region-grows]")
    func growingRegionMovesNothing() {
        let small = Place(
            video: CGSize(width: 1600, height: 1000),
            region: CGSize(width: 402, height: 251.25),
            zoom: 2
        )
        let large = Place(video: small.video, region: CGSize(width: 402, height: 406), zoom: 2)
        var cursor = small.cursor(around: CGPoint(x: 0.4, y: 0.25))
        let point = CGPoint(x: 0.4, y: 0.3)
        let before = small.drawn(point, with: cursor)
        cursor.fillRegion(large.region, videoSize: large.video)
        #expect(isNear(large.drawn(point, with: cursor), before, by: 0.01))
        #expect(large.shown(cursor) == CGRect(origin: .zero, size: large.region))
        cursor.fillRegion(small.region, videoSize: small.video)
        #expect(isNear(small.drawn(point, with: cursor), before, by: 0.01))
    }

    @Test("A region that gets lower keeps the arrow in the picture [control:picture-region-shrinks]")
    func lowerRegionKeepsTheArrow() {
        let large = Place(
            video: CGSize(width: 1600, height: 1000),
            region: CGSize(width: 402, height: 406),
            zoom: 2
        )
        var cursor = large.cursor(around: .zero)
        cursor.applyAbsolutePosition(normalizedX: 0.2, normalizedY: 0.75, isFromMouse: false)
        #expect(cursor.isCursorVisibleInViewport)
        cursor.fillRegion(CGSize(width: 402, height: 284), videoSize: large.video)
        #expect(cursor.isCursorVisibleInViewport)
        #expect(cursor.viewportOffset.x == 0)
    }

    @Test("Another Mac starts with no zoom and keeps the size of the region [control:picture-other-mac]")
    func anotherMacStartsOver() {
        let place = Place(video: CGSize(width: 1600, height: 1000), region: CGSize(width: 402, height: 874), zoom: 4)
        let next = place.cursor(around: .zero).startedOver
        #expect(next.zoomScale == 1 && next.settledZoom == 1 && next.settledZoomCount == 0)
        #expect(next.room == place.cursor().room)
        #expect(next.viewportOffset == .zero && next.normalizedPosition == CGPoint(x: 0.5, y: 0.5))
    }
}
