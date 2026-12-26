import CoreProtocol
import Testing
@testable import CapturePipeline

@Suite("The Size of the Picture of a Window")
struct WindowPictureSizeTests {
    struct Row: Sendable {
        let width: Double
        let height: Double
        var scaleFactor: UInt8 = 2
        let video: [Int]
        let picture: [UInt16]
    }

    @Test("The phone gets the Mac pixels that the full picture covers [control:content-window-size]", arguments: [
        Row(width: 800, height: 600, video: [1600, 1200], picture: [1600, 1200]),
        Row(width: 2560, height: 1440, video: [3840, 2160], picture: [5120, 2880]),
        Row(width: 1400, height: 1200, video: [2800, 2160], picture: [3111, 2400]),
        Row(width: 20, height: 20, scaleFactor: 1, video: [64, 64], picture: [64, 64])
    ])
    func startNamesTheFullPicture(row: Row) throws {
        let entry = try Self.entry(width: row.width, height: row.height, scaleFactor: row.scaleFactor)
        let info = try entry.surfaceInfo(ofPicture: entry.pictureSizeInPoints(
            inVideoOfWidth: row.video[0],
            height: row.video[1]
        ))
        #expect([info.width, info.height] == row.picture)
    }

    @Test("A window that grows gives a new size with the same video [control:content-window-grows]")
    func growingWindowGivesANewSize() throws {
        let geometry = try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 1600, height: 1000),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 1600, height: 1000),
            contentInVideoPixels: SurfaceRect(x: 0, y: 100, width: 1600, height: 1000),
            videoSize: ViewportPixels(width: 1600, height: 1200)
        )
        let info = try Self.entry(width: 800, height: 600, scaleFactor: 2)
            .surfaceInfo(ofPicture: geometry.pictureSizeInPoints)
        #expect((info.width, info.height) == (3200, 2400))
    }

    private static func entry(width: Double, height: Double, scaleFactor: UInt8) throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 1, ownerPID: 2, catalogRevision: 1),
                title: "Page",
                applicationName: "Browser",
                bundleID: nil,
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: width, height: height),
            scaleFactor: scaleFactor
        )
    }
}
