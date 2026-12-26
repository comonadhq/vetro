#if os(macOS)
    import CoreGraphics
    import CoreProtocol

    public extension CapturedWindowFrameGeometry {
        var pictureSizeInPoints: CGSize {
            CGSize(
                width: Double(videoSize.width) * contentInWindowPoints.width / contentInVideoPixels.width,
                height: Double(videoSize.height) * contentInWindowPoints.height / contentInVideoPixels.height
            )
        }
    }

    public extension AdvertisedWindowEntry {
        func surfaceInfo(ofPicture sizeInPoints: CGSize) throws(ProtocolError) -> WindowSurfaceInfo {
            try WindowSurfaceInfo(
                identity: descriptor.identity,
                title: descriptor.title,
                applicationName: descriptor.applicationName,
                width: UInt16(clamping: Int((sizeInPoints.width * videoScale).rounded())),
                height: UInt16(clamping: Int((sizeInPoints.height * videoScale).rounded())),
                scaleFactor: max(1, scaleFactor)
            )
        }

        internal var videoScale: Double {
            Double(max(1, min(2, scaleFactor)))
        }

        internal func pictureSizeInPoints(inVideoOfWidth width: Int, height: Int) -> CGSize {
            let pixelsPerPoint = min(
                Double(width) / windowFrameGlobalPoints.width,
                Double(height) / windowFrameGlobalPoints.height,
                videoScale
            )
            return CGSize(width: Double(width) / pixelsPerPoint, height: Double(height) / pixelsPerPoint)
        }
    }
#endif
