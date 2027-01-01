#if DEBUG
    import UIKit

    @MainActor
    enum FixturePicture {
        private static let plainColors = [
            "--vetro-ui-test-black-picture": UIColor.black,
            "--vetro-ui-test-white-picture": UIColor.white
        ]

        static var sampleRenderer: HardwareVideoRenderer {
            let isPlain = plainColors.keys.contains { ProcessInfo.processInfo.arguments.contains($0) }
            return isPlain ? HardwareVideoRenderer(sink: NoPicture()) : HardwareVideoRenderer()
        }

        static func present(
            on renderer: HardwareVideoRenderer,
            size: CGSize,
            desktop: SampleDesktop = SampleDesktop(),
            scene: SampleDesktop.Scene = .windows
        ) {
            guard let sample = picture(of: desktop, scene: scene, size: size).flatMap(ReadyVideoSample.init(picture:))
            else {
                return
            }
            renderer.present(sample, size: size, surfaceRevision: 1)
        }

        private static func picture(of desktop: SampleDesktop, scene: SampleDesktop.Scene, size: CGSize) -> CGImage? {
            guard let plain = plainColors.first(where: { ProcessInfo.processInfo.arguments.contains($0.key) }) else {
                return desktop.image(of: scene, pixels: size)
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                plain.value.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.cgImage
        }
    }

    private final class NoPicture: VideoSampleDisplaySink {
        var layerStatus = DisplayLayerStatus.rendering
        var isReadyForDisplay = true
        var onStatusDidFail: (() -> Void)?
        var onReadyForDisplayChanged: ((Bool) -> Void)?
        var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?

        func enqueue(_: ReadyVideoSample) {}
        func flushAndReset() {}
        func flushAndRemoveDisplayedImage() {}
    }
#endif
