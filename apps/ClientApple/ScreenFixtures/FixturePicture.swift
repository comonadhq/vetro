#if DEBUG
    import CoreMedia
    import UIKit

    @MainActor
    enum FixturePicture {
        static func present(on renderer: HardwareVideoRenderer, size: CGSize) {
            guard let sample = sample(from: desktop(size: size), size: size) else {
                return
            }
            renderer.presentFixturePicture(sample, size: size)
        }

        private static func desktop(size: CGSize) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                drawWallpaper(in: context.cgContext, size: size)
                let unit = size.height / 900
                drawMenuBar(width: size.width, unit: unit)
                drawWindow(
                    "Mail",
                    in: CGRect(x: 70 * unit, y: 90 * unit, width: size.width * 0.46, height: 520 * unit),
                    background: UIColor(white: 0.98, alpha: 1),
                    ink: UIColor(white: 0.15, alpha: 1),
                    unit: unit
                )
                drawWindow(
                    "Studio.swift",
                    in: CGRect(
                        x: size.width * 0.4,
                        y: 190 * unit,
                        width: size.width * 0.52,
                        height: 560 * unit
                    ),
                    background: UIColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1),
                    ink: UIColor(red: 0.8, green: 0.86, blue: 1, alpha: 1),
                    unit: unit
                )
            }
        }

        private static func drawWallpaper(in context: CGContext, size: CGSize) {
            let colors = [
                UIColor(red: 0.33, green: 0.49, blue: 0.66, alpha: 1).cgColor,
                UIColor(red: 0.67, green: 0.74, blue: 0.72, alpha: 1).cgColor,
                UIColor(red: 0.79, green: 0.62, blue: 0.45, alpha: 1).cgColor
            ]
            let space = CGColorSpaceCreateDeviceRGB()
            guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.55, 1])
            else {
                return
            }
            context.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: size.width * 0.7, y: size.height),
                options: [.drawsAfterEndLocation, .drawsBeforeStartLocation]
            )
        }

        private static func drawMenuBar(width: CGFloat, unit: CGFloat) {
            UIColor.black.withAlphaComponent(0.28).setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: 30 * unit)).fill()
            let bold = UIFont.systemFont(ofSize: 15 * unit, weight: .bold)
            let regular = UIFont.systemFont(ofSize: 15 * unit, weight: .medium)
            var x = 24 * unit
            for (index, title) in ["Xcode", "File", "Edit", "View", "Product", "Window"].enumerated() {
                let text = NSAttributedString(
                    string: title,
                    attributes: [.font: index == 0 ? bold : regular, .foregroundColor: UIColor.white]
                )
                text.draw(at: CGPoint(x: x, y: 6 * unit))
                x += text.size().width + 22 * unit
            }
        }

        private static func drawWindow(
            _ title: String,
            in frame: CGRect,
            background: UIColor,
            ink: UIColor,
            unit: CGFloat
        ) {
            let shape = UIBezierPath(roundedRect: frame, cornerRadius: 14 * unit)
            background.setFill()
            shape.fill()
            let lights: [UIColor] = [.systemRed, .systemYellow, .systemGreen]
            for (index, color) in lights.enumerated() {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(
                    x: frame.minX + (18 + CGFloat(index) * 22) * unit,
                    y: frame.minY + 15 * unit,
                    width: 14 * unit,
                    height: 14 * unit
                )).fill()
            }
            NSAttributedString(
                string: title,
                attributes: [.font: UIFont.systemFont(ofSize: 16 * unit, weight: .semibold), .foregroundColor: ink]
            ).draw(at: CGPoint(x: frame.minX + 96 * unit, y: frame.minY + 12 * unit))
            ink.withAlphaComponent(0.4).setFill()
            for (index, share) in [0.62, 0.84, 0.47, 0.74, 0.55, 0.8, 0.36, 0.68, 0.5, 0.77].enumerated() {
                UIBezierPath(
                    roundedRect: CGRect(
                        x: frame.minX + 28 * unit,
                        y: frame.minY + (70 + CGFloat(index) * 42) * unit,
                        width: (frame.width - 56 * unit) * share,
                        height: 12 * unit
                    ),
                    cornerRadius: 6 * unit
                ).fill()
            }
        }

        private static func sample(from image: UIImage, size: CGSize) -> ReadyVideoSample? {
            guard let picture = image.cgImage else {
                return nil
            }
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
