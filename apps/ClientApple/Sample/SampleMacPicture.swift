import CoreGraphics
import CoreMedia
import CoreVideo

extension SampleDesktop {
    @concurrent
    func frame(pixels: CGSize) async -> ReadyVideoSample? {
        image(pixels: pixels).flatMap(ReadyVideoSample.init(picture:))
    }
}

extension ReadyVideoSample {
    init?(picture: CGImage) {
        guard let pixels = Self.pixels(of: picture) else {
            return nil
        }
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
        self.init(unsafeBuffer: result)
    }

    private static func pixels(of picture: CGImage) -> CVPixelBuffer? {
        let attributes = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ] as CFDictionary
        let (width, height) = (picture.width, picture.height)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &pixels)
        guard let pixels else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let context else {
            return nil
        }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }
}
