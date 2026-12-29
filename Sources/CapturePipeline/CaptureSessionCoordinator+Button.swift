#if os(macOS)
    import CoreImage
    import CoreProtocol
    import Foundation

    public extension CaptureSessionCoordinator {
        func sharedButton(
            _ area: PictureFrame,
            ownerID: UUID,
            revision: UInt64,
            while allowed: @Sendable () -> Bool
        ) async -> CGImage? {
            guard isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  let frame = latestFrame, frame.isSent, allowed(), !Task.isCancelled else { return nil }
            let epoch = captureEpoch
            let image = await frame.buffer.buttonImage(area)
            guard isCapturing, activeOwnerID == ownerID, activeSurfaceRevision == revision,
                  captureEpoch == epoch, allowed(), !Task.isCancelled else { return nil }
            return image
        }
    }

    private extension CapturedPixelBuffer {
        static let renderer = CIContext(options: [.cacheIntermediates: false])

        @concurrent
        func buttonImage(_ frame: PictureFrame) async -> CGImage? {
            let scaleX = CGFloat(width) / CGFloat(PictureFrame.whole)
            let scaleY = CGFloat(height) / CGFloat(PictureFrame.whole)
            let left = ceil(CGFloat(frame.x) * scaleX)
            let right = floor(CGFloat(Int(frame.x) + Int(frame.width)) * scaleX)
            let bottom = ceil(CGFloat(PictureFrame.whole - Int(frame.y) - Int(frame.height)) * scaleY)
            let top = floor(CGFloat(PictureFrame.whole - Int(frame.y)) * scaleY)
            let rect = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
            guard rect.width >= 12, rect.height >= 10, rect.width <= 1320, rect.height <= 300 else { return nil }
            return Self.renderer.createCGImage(CIImage(cvPixelBuffer: rawValue), from: rect)
        }
    }
#endif
