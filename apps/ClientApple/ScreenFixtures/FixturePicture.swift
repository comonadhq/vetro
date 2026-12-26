#if DEBUG
    import CoreMedia
    import UIKit

    @MainActor
    enum FixturePicture {
        private static let plainColors = [
            "--vetro-ui-test-black-picture": UIColor.black,
            "--vetro-ui-test-white-picture": UIColor.white
        ]

        static func present(
            on renderer: HardwareVideoRenderer,
            size: CGSize,
            desktop: SampleDesktop = SampleDesktop()
        ) {
            guard let sample = picture(of: desktop, size: size).flatMap({ sample(from: $0, size: size) }) else {
                return
            }
            renderer.presentFixturePicture(sample, size: size)
        }

        private static func picture(of desktop: SampleDesktop, size: CGSize) -> CGImage? {
            guard let plain = plainColors.first(where: { ProcessInfo.processInfo.arguments.contains($0.key) }) else {
                return desktop.image(pixels: size)
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                plain.value.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.cgImage
        }

        private static func sample(from picture: CGImage, size: CGSize) -> ReadyVideoSample? {
            var pixels: CVPixelBuffer?
            let attributes = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ] as CFDictionary
            let (width, height) = (Int(size.width), Int(size.height))
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &pixels)
            guard let pixels else {
                return nil
            }
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixels),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
            context?.draw(picture, in: CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            var description: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil,
                imageBuffer: pixels,
                formatDescriptionOut: &description
            )
            guard let description else {
                return nil
            }
            var timing = CMSampleTimingInfo(
                duration: .invalid,
                presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                decodeTimeStamp: .invalid
            )
            var result: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil,
                imageBuffer: pixels,
                formatDescription: description,
                sampleTiming: &timing,
                sampleBufferOut: &result
            )
            guard let result else {
                return nil
            }
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(
                result,
                createIfNecessary: true
            ) as? [NSMutableDictionary] {
                attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
            }
            return ReadyVideoSample(unsafeBuffer: result)
        }
    }
#endif
