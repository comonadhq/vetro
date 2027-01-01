import CapturePipeline
import CoreProtocol
import Foundation

/// Answers each picture with a small packet, so a Session starts with no video hardware.
actor InstantEncoder: VideoFrameEncoder {
    private let configuration: VideoEncoderConfiguration
    private var sequence: UInt64 = 0
    private var owesKeyframe = true

    init(_ configuration: VideoEncoderConfiguration) {
        self.configuration = configuration
    }

    func encodeFrame(
        pixelBuffer _: CapturedPixelBuffer,
        presentationTimestampUs: UInt64,
        forceKeyframe: Bool
    ) async throws(CaptureError) -> VideoFramePacket {
        let isKeyframe = owesKeyframe || forceKeyframe
        defer {
            sequence += 1
            owesKeyframe = false
        }
        do {
            return try VideoFramePacket(
                sequence: sequence,
                timestampUs: presentationTimestampUs,
                codec: configuration.codec,
                isKeyframe: isKeyframe,
                width: UInt16(clamping: configuration.width),
                height: UInt16(clamping: configuration.height),
                payload: Data([0x00, 0x00, 0x00, 0x01, isKeyframe ? 0x26 : 0x02])
            )
        } catch {
            throw .streamFailed("\(error)")
        }
    }

    func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}

    func requestNextKeyframe() async {
        owesKeyframe = true
    }

    func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
        false
    }

    func invalidate() async {}
}

let instantEncoder: CaptureSessionCoordinator.EncoderFactory = { InstantEncoder($0) }
