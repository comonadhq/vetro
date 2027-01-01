import CoreGraphics
import CoreMedia
import Testing
@testable import VetroClient

@Suite("The drawn picture of the sample Mac")
@MainActor
struct SampleMacPictureTests {
    @Test(
        "A drawn picture opens the input, and each loss asks for one new picture [control:sample-mac-picture]"
    )
    func drawnPictureOpensItsSurface() throws {
        let sink = SpyVideoDisplaySink()
        var asked = 0
        let renderer = HardwareVideoRenderer(sink: sink) { asked += 1 }
        let size = CGSize(width: 1920, height: 1200)
        let sample = try #require(SampleDesktop().image(pixels: size).flatMap(ReadyVideoSample.init(picture:)))
        renderer.applyAuthoritativeSurfaceRevision(1)
        #expect(asked == 0)

        renderer.present(sample, size: size, surfaceRevision: 1)
        #expect(renderer.presentedSurfaceRevision == 1)
        #expect(renderer.videoSize == size)
        #expect(renderer.hasRenderedFrame)
        #expect(!renderer.isWaitingForPicture)

        renderer.handleSceneDidEnterBackground()
        #expect(renderer.presentedSurfaceRevision == nil)
        renderer.handleSceneDidBecomeActive()
        #expect(asked == 1)
        renderer.present(sample, size: size, surfaceRevision: 1)
        #expect(renderer.presentedSurfaceRevision == nil)
        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 1)
        #expect(asked == 1)
    }

    @Test("A picture of an older surface draws nothing [control:sample-mac-picture-old]")
    func olderPictureDrawsNothing() throws {
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let size = CGSize(width: 64, height: 40)
        let sample = try #require(SampleDesktop().image(pixels: size).flatMap(ReadyVideoSample.init(picture:)))
        renderer.applyAuthoritativeSurfaceRevision(3)
        renderer.present(sample, size: size, surfaceRevision: 2)
        renderer.applyAuthoritativeSurfaceRevision(0)
        renderer.present(sample, size: size, surfaceRevision: 3)
        #expect(sink.enqueuedSamples.isEmpty)
        #expect(renderer.videoSize == .zero)
        #expect(renderer.presentedSurfaceRevision == nil)
    }

    @Test(
        "Vetro draws one picture fast enough for a window that moves [control:sample-mac-picture-time]",
        .enabled(if: FullRun.isOn)
    )
    func onePictureIsFast() throws {
        var desktop = SampleDesktop()
        let size = CGSize(width: 1920, height: 1200)
        _ = desktop.image(pixels: size)
        let clock = ContinuousClock()
        let times = try (0 ..< 5).map { step in
            desktop.offsets[.budget] = CGPoint(x: step * 10, y: 0)
            return try clock.measure {
                _ = try #require(desktop.image(pixels: size).flatMap(ReadyVideoSample.init(picture:)))
            }
        }
        #expect(try #require(times.min()) < .milliseconds(250), "\(times)")
    }
}
