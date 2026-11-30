import AVFoundation
import CoreGraphics
import CoreMedia
import CoreProtocol
import CoreVideo
import Foundation
import Synchronization
import Testing
import VideoToolbox
@testable import VetroClient

@MainActor
private final class SpyVideoDisplaySink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var onStatusDidFail: (() -> Void)?
    private(set) var enqueuedBuffers: [CMSampleBuffer] = []
    private(set) var flushAndResetCount = 0

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        enqueuedBuffers.append(sampleBuffer)
    }

    func flushAndReset() {
        flushAndResetCount += 1
        layerStatus = .unknown
    }

    func simulateFailure() {
        layerStatus = .failed
        onStatusDidFail?()
    }
}

private enum TestVideoEncoderHelper {
    private static let startCode = Data([0x00, 0x00, 0x00, 0x01])

    static func encodeSamplePackets(codec: VideoCodec) throws -> (keyframe: VideoFramePacket, delta: VideoFramePacket) {
        var session: VTCompressionSession?
        let codecType: CMVideoCodecType = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let createStatus = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: 320,
            height: 180,
            codecType: codecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard createStatus == noErr, let activeSession = session else {
            throw ProtocolError.valueOutOfRange("VTCompressionSessionCreate failed \(createStatus)")
        }
        defer { VTCompressionSessionInvalidate(activeSession) }

        VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(
            activeSession,
            key: kVTCompressionPropertyKey_AllowFrameReordering,
            value: kCFBooleanFalse
        )
        VTCompressionSessionPrepareToEncodeFrames(activeSession)

        let keyData = try encodeSingleFrame(
            session: activeSession,
            codec: codec,
            fillByte: 0x20,
            timestampUs: 1_000_000,
            forceKeyframe: true
        )
        let deltaData = try encodeSingleFrame(
            session: activeSession,
            codec: codec,
            fillByte: 0x90,
            timestampUs: 1_016_667,
            forceKeyframe: false
        )

        let keyPacket = try VideoFramePacket(
            sequence: 0,
            timestampUs: 1_000_000,
            codec: codec,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyData
        )
        let deltaPacket = try VideoFramePacket(
            sequence: 1,
            timestampUs: 1_016_667,
            codec: codec,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaData
        )
        return (keyPacket, deltaPacket)
    }

    private static func encodeSingleFrame(
        session: VTCompressionSession,
        codec: VideoCodec,
        fillByte: UInt8,
        timestampUs: UInt64,
        forceKeyframe: Bool
    ) throws -> Data {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let pbStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            320,
            180,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard pbStatus == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw ProtocolError.valueOutOfRange("CVPixelBufferCreate failed \(pbStatus)")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, Int32(fillByte), CVPixelBufferGetBytesPerRow(buffer) * 180)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let encodedResult = Mutex<(status: OSStatus, data: Data)>((noErr, Data()))
        let properties: CFDictionary? = forceKeyframe
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary
            : nil
        let pts = CMTime(value: Int64(timestampUs), timescale: 1_000_000)

        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: buffer,
            presentationTimeStamp: pts,
            duration: CMTime(value: 1, timescale: 60),
            frameProperties: properties,
            infoFlagsOut: nil
        ) { callbackStatus, _, sampleBuffer in
            guard callbackStatus == noErr, let sampleBuffer else {
                encodedResult.withLock { $0.status = callbackStatus }
                return
            }
            let data = Self.extractAnnexB(from: sampleBuffer, codec: codec, includeParamSets: forceKeyframe)
            encodedResult.withLock { $0.data = data }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        let result = encodedResult.withLock { $0 }
        guard status == noErr, result.status == noErr, !result.data.isEmpty else {
            throw ProtocolError.valueOutOfRange("VT encode failed \(status)/\(result.status)")
        }
        return result.data
    }

    private static func extractAnnexB(
        from sampleBuffer: CMSampleBuffer,
        codec: VideoCodec,
        includeParamSets: Bool
    ) -> Data {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let block = CMSampleBufferGetDataBuffer(sampleBuffer)
        else {
            return Data()
        }
        var output = Data()
        let headerLength = appendParameterSets(
            from: format,
            codec: codec,
            includeParamSets: includeParamSets,
            into: &output
        )
        appendLengthPrefixedNALUs(from: block, lengthSize: headerLength, into: &output)
        return output
    }

    private static func appendParameterSets(
        from format: CMFormatDescription,
        codec: VideoCodec,
        includeParamSets: Bool,
        into output: inout Data
    ) -> Int {
        var count = 0
        var headerLength: Int32 = 4
        if codec == .h264 {
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format,
                parameterSetIndex: 0,
                parameterSetPointerOut: nil,
                parameterSetSizeOut: nil,
                parameterSetCountOut: &count,
                nalUnitHeaderLengthOut: &headerLength
            )
        } else {
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                format,
                parameterSetIndex: 0,
                parameterSetPointerOut: nil,
                parameterSetSizeOut: nil,
                parameterSetCountOut: &count,
                nalUnitHeaderLengthOut: &headerLength
            )
        }
        guard includeParamSets else {
            return Int(headerLength)
        }
        for idx in 0 ..< count {
            var ptr: UnsafePointer<UInt8>?
            var size = 0
            if codec == .h264 {
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format,
                    parameterSetIndex: idx,
                    parameterSetPointerOut: &ptr,
                    parameterSetSizeOut: &size,
                    parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil
                )
            } else {
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format,
                    parameterSetIndex: idx,
                    parameterSetPointerOut: &ptr,
                    parameterSetSizeOut: &size,
                    parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil
                )
            }
            if let ptr, size > 0 {
                output.append(startCode)
                output.append(ptr, count: size)
            }
        }
        return Int(headerLength)
    }

    private static func appendLengthPrefixedNALUs(
        from block: CMBlockBuffer,
        lengthSize: Int,
        into output: inout Data
    ) {
        let total = CMBlockBufferGetDataLength(block)
        var raw = Data(count: total)
        raw.withUnsafeMutableBytes { buf in
            if let base = buf.baseAddress {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: total, destination: base)
            }
        }
        var offset = 0
        while offset + lengthSize <= raw.count {
            var nalLen = 0
            for idx in 0 ..< lengthSize {
                nalLen = (nalLen << 8) | Int(raw[offset + idx])
            }
            offset += lengthSize
            guard nalLen > 0, offset + nalLen <= raw.count else {
                break
            }
            output.append(startCode)
            output.append(raw[offset ..< (offset + nalLen)])
            offset += nalLen
        }
    }
}

@MainActor
@Suite("HardwareVideoRenderer and Predicted Cursor")
struct HardwareVideoRendererTests {
    @Test(
        "Decodes HEVC and H.264 frames and updates Predicted Cursor [control:client-video-render-cursor]",
        arguments: [VideoCodec.hevc, VideoCodec.h264]
    )
    func decodesEncodedFramesAndAdvancesPredictedCursor(codec: VideoCodec) throws {
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: codec)
        let sink = SpyVideoDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) {
            keyframeRequestCount += 1
        }

        let keyOutcome = renderer.decodeFrame(keyPacket)
        #expect(keyOutcome == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(renderer.renderedFrameCount == 1)
        #expect(renderer.activeCodec == codec)
        #expect(renderer.videoSize == CGSize(width: 320, height: 180))
        #expect(sink.enqueuedBuffers.count == 1)

        let deltaOutcome = renderer.decodeFrame(deltaPacket)
        #expect(deltaOutcome == .rendered(sequence: 1, isKeyframe: false))
        #expect(renderer.renderedFrameCount == 2)
        #expect(sink.enqueuedBuffers.count == 2)
        #expect(keyframeRequestCount == 0)

        var cursor = PredictedCursorState()
        #expect(cursor.normalizedPosition == CGPoint(x: 0.5, y: 0.5))
        cursor.setZoomScale(2.0)
        let moved = cursor.applyRelativeDelta(
            dx: 160,
            dy: 90,
            surfaceSize: CGSize(width: 320, height: 180),
            sensitivity: 1.0
        )
        #expect(moved == CGPoint(x: 1.0, y: 1.0))
        #expect(cursor.viewportOffset == CGPoint(x: 0.5, y: 0.5))
        let screenPoint = cursor.cursorPoint(in: CGSize(width: 320, height: 180))
        #expect(screenPoint == CGPoint(x: 320, y: 180))
    }

    @Test(
        "Failed layer resets decoder and emits 1 requestKeyframe [control:client-video-failed-recovery]"
    )
    func failedLayerResetsDecoderAndRequestsSingleKeyframe() throws {
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        let sink = SpyVideoDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) {
            keyframeRequestCount += 1
        }

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))

        sink.simulateFailure()
        #expect(sink.flushAndResetCount == 1)
        #expect(renderer.recoveryState == .recoveringAfterFailure)
        #expect(keyframeRequestCount == 1)

        sink.simulateFailure()
        #expect(sink.flushAndResetCount == 2)
        #expect(sink.layerStatus != .failed)
        #expect(keyframeRequestCount == 1)

        let droppedDelta = try VideoFramePacket(
            sequence: 2,
            timestampUs: 1_033_333,
            codec: .h264,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(droppedDelta) == .droppedAwaitingKeyframe)
        #expect(renderer.droppedFramesAwaitingKeyframe == 1)
        #expect(sink.enqueuedBuffers.count == 2)
        #expect(keyframeRequestCount == 1)

        sink.layerStatus = .rendering
        let recoveryKey = try VideoFramePacket(
            sequence: 3,
            timestampUs: 1_050_000,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyPacket.payload
        )
        #expect(renderer.decodeFrame(recoveryKey) == .rendered(sequence: 3, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(sink.enqueuedBuffers.count == 3)
        #expect(keyframeRequestCount == 1)
    }

    @Test("Sequence gap drops broken delta frame and emits 1 requestKeyframe until fresh IDR")
    func sequenceGapTriggersSingleKeyframeRecovery() throws {
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .hevc)
        let sink = SpyVideoDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) {
            keyframeRequestCount += 1
        }

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        let gappedDelta = try VideoFramePacket(
            sequence: 5,
            timestampUs: 1_083_333,
            codec: .hevc,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(gappedDelta) == .droppedAwaitingKeyframe)
        #expect(renderer.recoveryState == .awaitingKeyframe)
        #expect(keyframeRequestCount == 1)

        let nextDelta = try VideoFramePacket(
            sequence: 6,
            timestampUs: 1_100_000,
            codec: .hevc,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(nextDelta) == .droppedAwaitingKeyframe)
        #expect(keyframeRequestCount == 1)

        let freshIDR = try VideoFramePacket(
            sequence: 7,
            timestampUs: 1_116_667,
            codec: .hevc,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyPacket.payload
        )
        #expect(renderer.decodeFrame(freshIDR) == .rendered(sequence: 7, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(keyframeRequestCount == 1)
    }

    @Test("Predicted cursor aligns with aspect-fitted video rect in letterboxed and pillarboxed containers")
    func predictedCursorUsesFittedVideoRect() {
        let letterboxRect = PredictedCursorState.fittedVideoRect(
            videoSize: CGSize(width: 1600, height: 900),
            in: CGSize(width: 390, height: 400)
        )
        #expect(abs(letterboxRect.origin.x - 0) < 0.001)
        #expect(abs(letterboxRect.origin.y - 90.3125) < 0.001)
        #expect(abs(letterboxRect.width - 390) < 0.001)
        #expect(abs(letterboxRect.height - 219.375) < 0.001)

        let pillarboxRect = PredictedCursorState.fittedVideoRect(
            videoSize: CGSize(width: 900, height: 1600),
            in: CGSize(width: 400, height: 400)
        )
        #expect(abs(pillarboxRect.origin.x - 87.5) < 0.001)
        #expect(abs(pillarboxRect.origin.y - 0) < 0.001)
        #expect(abs(pillarboxRect.width - 225) < 0.001)
        #expect(abs(pillarboxRect.height - 400) < 0.001)

        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0, y: 0))
        let topLeft = cursor.cursorPoint(
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(topLeft.x - 0) < 0.001)
        #expect(abs(topLeft.y - 90.3125) < 0.001)

        cursor.applyAbsolutePosition(normalizedX: 1, normalizedY: 1)
        let bottomRight = cursor.cursorPoint(
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(bottomRight.x - 390) < 0.001)
        #expect(abs(bottomRight.y - 309.6875) < 0.001)
    }
}
