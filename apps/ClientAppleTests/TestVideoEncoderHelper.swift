import CoreMedia
import CoreProtocol
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox
@testable import VetroClient

enum TestVideoEncoderHelper {
    private static let startCode = Data([0x00, 0x00, 0x00, 0x01])

    static func encodeSamplePackets(codec: VideoCodec) throws -> (keyframe: VideoFramePacket, delta: VideoFramePacket) {
        let stream = try encodeStreamPackets(codec: codec, frameCount: 2)
        return (stream[0], stream[1])
    }

    static func encodeStreamPackets(codec: VideoCodec, frameCount: Int) throws -> [VideoFramePacket] {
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

        var packets: [VideoFramePacket] = []
        packets.reserveCapacity(frameCount)
        let frameDurationUs: UInt64 = 16667
        for index in 0 ..< frameCount {
            let isKeyframe = index == 0
            let timestampUs: UInt64 = 1_000_000 + UInt64(index) * frameDurationUs
            let fillByte = UInt8((0x20 + index * 3) & 0xFF)
            let payload = try encodeSingleFrame(
                session: activeSession,
                codec: codec,
                fillByte: fillByte,
                timestampUs: timestampUs,
                forceKeyframe: isKeyframe
            )
            let packet = try VideoFramePacket(
                sequence: UInt64(index),
                timestampUs: timestampUs,
                codec: codec,
                isKeyframe: isKeyframe,
                width: 320,
                height: 180,
                payload: payload
            )
            packets.append(packet)
        }
        return packets
    }

    static func measureVideoToolboxDecodeFPS(
        for packets: [VideoFramePacket]
    ) throws -> (decodedCount: Int, measuredFPS: Double) {
        let converter = AnnexBToSampleBufferConverter()
        let buffers = try packets.map { try converter.convert($0) }
        guard let firstBuffer = buffers.first,
              let formatDescription = CMSampleBufferGetFormatDescription(firstBuffer)
        else {
            throw ProtocolError.valueOutOfRange("Missing format description for decode benchmark")
        }

        var session: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: nil,
            imageBufferAttributes: nil,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        guard createStatus == noErr, let activeSession = session else {
            throw ProtocolError.valueOutOfRange("VTDecompressionSessionCreate failed \(createStatus)")
        }
        defer { VTDecompressionSessionInvalidate(activeSession) }

        let decodedState = Mutex<(count: Int, errorStatus: OSStatus)>((0, noErr))
        let start = ContinuousClock.now
        for sampleBuffer in buffers {
            let status = VTDecompressionSessionDecodeFrame(
                activeSession,
                sampleBuffer: sampleBuffer,
                flags: [],
                infoFlagsOut: nil
            ) { callbackStatus, _, imageBuffer, _, _ in
                decodedState.withLock { state in
                    if callbackStatus != noErr {
                        state.errorStatus = callbackStatus
                    } else if let imageBuffer,
                              CVPixelBufferGetWidth(imageBuffer) == 320,
                              CVPixelBufferGetHeight(imageBuffer) == 180 {
                        state.count += 1
                    }
                }
            }
            guard status == noErr else {
                throw ProtocolError.valueOutOfRange("VTDecompressionSessionDecodeFrame failed \(status)")
            }
        }
        let waitStatus = VTDecompressionSessionWaitForAsynchronousFrames(activeSession)
        let elapsed = start.duration(to: ContinuousClock.now)
        let result = decodedState.withLock { $0 }
        guard waitStatus == noErr, result.errorStatus == noErr else {
            throw ProtocolError.valueOutOfRange("VT decode wait failed \(waitStatus)/\(result.errorStatus)")
        }
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return (result.count, Double(result.count) / max(seconds, 1e-6))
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
