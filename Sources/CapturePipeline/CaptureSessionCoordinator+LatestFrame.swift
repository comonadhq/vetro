#if os(macOS)
    import CoreProtocol

    struct LatestCapturedFrame {
        let buffer: CapturedPixelBuffer
        let timestampUs: UInt64
        var isSent = false
    }

    extension CaptureSessionCoordinator {
        func handleCapturedFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, epoch: UInt64) async {
            guard isCapturing, captureEpoch == epoch, isNewestCapture(timestampUs) else {
                return
            }
            await storeAndSend(buffer, timestampUs: timestampUs, epoch: epoch)
        }

        func isNewestCapture(_ timestampUs: UInt64) -> Bool {
            guard timestampUs >= newestCaptureTimestampUs else {
                droppedFrameCount &+= 1
                return false
            }
            newestCaptureTimestampUs = timestampUs
            return true
        }

        func storeAndSend(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, epoch: UInt64) async {
            latestFrame = LatestCapturedFrame(buffer: buffer, timestampUs: timestampUs)
            if isEncodingFrame || (dropUntilKeyframe && !pendingForceKeyframe) {
                droppedFrameCount &+= 1
                return
            }
            await sendLatestFrame(epoch: epoch)
        }

        func sendLatestFrame(epoch: UInt64) async {
            var triesLeft = 3
            while triesLeft > 0, isCapturing, captureEpoch == epoch, !isEncodingFrame, let frame = latestFrame,
                  pendingForceKeyframe || !(frame.isSent || dropUntilKeyframe) {
                if await encodeAndSend(frame, epoch: epoch) {
                    triesLeft = 3
                } else if latestFrame?.timestampUs == frame.timestampUs {
                    triesLeft -= 1
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }

        private func encodeAndSend(_ frame: LatestCapturedFrame, epoch: UInt64) async -> Bool {
            guard let activeEncoder = encoder, let handler = packetHandler else {
                return false
            }
            isEncodingFrame = true
            let shouldForceKeyframe = pendingForceKeyframe
            pendingForceKeyframe = false
            let frameSurfaceRevision = activeSurfaceRevision
            let timestampUs = max(frame.timestampUs, lastEncodedTimestampUs &+ 1)
            lastEncodedTimestampUs = timestampUs
            defer {
                if captureEpoch == epoch {
                    isEncodingFrame = false
                }
            }
            guard let rawPacket = try? await activeEncoder.encodeFrame(
                pixelBuffer: frame.buffer,
                presentationTimestampUs: timestampUs,
                forceKeyframe: shouldForceKeyframe
            ) else {
                if shouldForceKeyframe, captureEpoch == epoch {
                    pendingForceKeyframe = true
                }
                droppedFrameCount &+= 1
                return false
            }
            guard isCapturing, captureEpoch == epoch, activeSurfaceRevision == frameSurfaceRevision,
                  let packet = tagPacketRevision(rawPacket, revision: frameSurfaceRevision)
            else {
                droppedFrameCount &+= 1
                return false
            }
            if packet.isKeyframe {
                dropUntilKeyframe = false
            }
            await handler(packet)
            guard isCapturing, captureEpoch == epoch else {
                return false
            }
            encodedFrameCount &+= 1
            if latestFrame?.timestampUs == frame.timestampUs {
                latestFrame?.isSent = true
            }
            return true
        }

        private func tagPacketRevision(_ packet: VideoFramePacket, revision: UInt64) -> VideoFramePacket? {
            if packet.surfaceRevision == revision {
                return packet
            }
            return try? VideoFramePacket(
                surfaceRevision: revision,
                sequence: packet.sequence,
                timestampUs: packet.timestampUs,
                codec: packet.codec,
                isKeyframe: packet.isKeyframe,
                width: packet.width,
                height: packet.height,
                payload: packet.payload
            )
        }
    }
#endif
