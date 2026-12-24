import Foundation
import Testing
@testable import CoreProtocol

@Suite("CaptureSurface, RetinaDisplayMode, RevisionCounter, and WindowInputGeometry")
struct CaptureSurfaceTests {
    @Test(
        "The Mac display keeps the shape of the request within the limits [control:device-display-shape]",
        arguments: [
            ShapeCase(viewport: (1920, 1028), points: (960, 514)),
            ShapeCase(viewport: (1028, 1920), points: (514, 960)),
            ShapeCase(viewport: (1280, 960), points: (640, 480)),
            ShapeCase(viewport: (2752, 2064), points: (1376, 1032)),
            ShapeCase(viewport: (2580, 3440), points: (1200, 1600)),
            ShapeCase(viewport: (400, 300), points: (640, 480)),
            ShapeCase(viewport: (6000, 1000), points: (2560, 426)),
            ShapeCase(viewport: (ViewportPixels.maxDimension, ViewportPixels.minDimension), points: (2560, 320)),
            ShapeCase(viewport: (ViewportPixels.minDimension, ViewportPixels.maxDimension), points: (320, 1600))
        ]
    )
    func displayKeepsTheShape(shape: ShapeCase) throws {
        let viewport = try ViewportPixels(width: shape.viewport.0, height: shape.viewport.1)
        let mode = RetinaDisplayMode.resolve(VirtualDisplayRequest(viewport: viewport, aspect: .viewport))
        #expect(mode == RetinaDisplayMode(pointWidth: shape.points.0, pointHeight: shape.points.1))
    }

    @Test("The 16:10 value of an earlier phone still gives 1920 x 1200")
    func earlierAspectStays() throws {
        let phone = try ViewportPixels(width: 1179, height: 2556)
        let mode = RetinaDisplayMode.resolve(VirtualDisplayRequest(viewport: phone, aspect: .retina16by10))
        #expect(mode == RetinaDisplayMode(pointWidth: 1920, pointHeight: 1200))
    }

    @Test("WindowInputGeometry maps content pixels and rejects padding [control:vd-window-mapping]")
    func windowGeometryMappingAndPaddingRejection() throws {
        let sessionID = UUID()
        let identity = try WindowIdentity(windowID: 44, ownerPID: 777, catalogRevision: 2)
        let token = try SurfaceToken(sessionID: sessionID, revision: 3)
        let geometry = try WindowInputGeometry(
            identity: identity,
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 200, width: 800, height: 600),
            contentInWindowPoints: SurfaceRect(x: 0, y: 28, width: 800, height: 572),
            contentInVideoPixels: SurfaceRect(x: 160, y: 0, width: 1600, height: 1144),
            videoSize: ViewportPixels(width: 1920, height: 1144)
        )

        #expect(geometry.point(normalizedX: 0.05, normalizedY: 0.5) == nil)
        #expect(geometry.point(normalizedX: 0.95, normalizedY: 0.5) == nil)

        let center = try #require(geometry.point(normalizedX: 0.5, normalizedY: 0.5))
        #expect(abs(center.x - 500.0) < 0.01)
        #expect(abs(center.y - 514.0) < 0.01)

        let topLeftNormalizedX = Float(160.0 / 1920.0)
        let topLeft = try #require(geometry.point(normalizedX: topLeftNormalizedX, normalizedY: 0.0))
        #expect(abs(topLeft.x - 100.0) < 0.01)
        #expect(abs(topLeft.y - 228.0) < 0.01)
    }

    @Test(
        "RevisionCounter and wire decoders reject zero revisions and UInt64.max wrap [control:vd-revision-exhaustion]"
    )
    func revisionZeroAndExhaustionSafety() throws {
        var counter = RevisionCounter(startingAt: UInt64.max - 1)
        #expect(try counter.next() == UInt64.max)
        #expect(throws: ProtocolError.valueOutOfRange("revision counter exhausted")) {
            _ = try counter.next()
        }
        #expect(counter.isExhausted == true)

        #expect(throws: ProtocolError.valueOutOfRange("surface revision must be positive")) {
            _ = try SurfaceToken(sessionID: UUID(), revision: 0)
        }
        #expect(throws: ProtocolError.valueOutOfRange("catalog revision must be positive")) {
            _ = try WindowIdentity(windowID: 1, ownerPID: 1, catalogRevision: 0)
        }
        let displayInfo = try DisplaySurfaceInfo(
            displayID: 1,
            isVirtual: false,
            aspect: nil,
            width: 1920,
            height: 1080,
            scaleFactor: 2
        )
        #expect(throws: ProtocolError.valueOutOfRange("active surface revision must be positive")) {
            _ = try SurfaceOutcome(requestID: nil, surfaceRevision: 0, surface: .display(displayInfo))
        }
        #expect(throws: ProtocolError.valueOutOfRange("unavailable surface must use revision 0")) {
            _ = try SurfaceOutcome(
                requestID: nil,
                surfaceRevision: 1,
                surface: .unavailable(.noDisplays)
            )
        }
    }

    @Test("v1 hello and welcome wire fixtures fail with unsupportedProtocolVersion before body decode")
    func v1WireFixturesRejectWithUnsupportedVersion() {
        var truncatedV1Hello = BinaryWriter()
        truncatedV1Hello.writeUInt8(1)
        truncatedV1Hello.writeUInt16(1)
        #expect(throws: ProtocolError.unsupportedProtocolVersion(1)) {
            _ = try ControlMessage.decode(truncatedV1Hello.data)
        }

        var truncatedV1Welcome = BinaryWriter()
        truncatedV1Welcome.writeUInt8(2)
        truncatedV1Welcome.writeUInt16(1)
        #expect(throws: ProtocolError.unsupportedProtocolVersion(1)) {
            _ = try ControlMessage.decode(truncatedV1Welcome.data)
        }
    }
}

struct ShapeCase: Sendable {
    let viewport: (UInt32, UInt32)
    let points: (UInt32, UInt32)
}
