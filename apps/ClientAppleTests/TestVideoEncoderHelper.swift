import CoreMedia
import CoreProtocol
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox
@testable import VetroClient

enum TestVideoEncoderHelper {
    typealias SamplePackets = (keyframe: VideoFramePacket, delta: VideoFramePacket)

    private static let startCode = Data([0x00, 0x00, 0x00, 0x01])
    private static let cachedSamplePackets = Mutex<[VideoCodec: SamplePackets]>([:])

    static func encodeSamplePackets(codec: VideoCodec) throws -> SamplePackets {
        if let cached = cachedSamplePackets.withLock({ $0[codec] }) {
            return cached
        }
        let stream = try encodeStreamPackets(codec: codec, frameCount: 2)
        let packets: SamplePackets = (stream[0], stream[1])
        cachedSamplePackets.withLock { $0[codec] = packets }
        return packets
    }

    static func encodeStreamPackets(
        codec: VideoCodec,
        frameCount: Int,
        startingSequence: UInt64 = 0,
        startingTimestampUs: UInt64 = 1_000_000,
        fillByteForIndex: (Int) -> UInt8 = { $0.isMultiple(of: 2) ? 0x20 : 0xE0 }
    ) throws -> [VideoFramePacket] {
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
            let timestampUs = startingTimestampUs + UInt64(index) * frameDurationUs
            let fillByte = fillByteForIndex(index)
            let payload = try encodeSingleFrame(
                session: activeSession,
                codec: codec,
                fillByte: fillByte,
                timestampUs: timestampUs,
                forceKeyframe: isKeyframe
            )
            let packet = try VideoFramePacket(
                sequence: startingSequence + UInt64(index),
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

    static func sampleCenterLuma(from pixelBuffer: CVPixelBuffer) -> UInt8? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let planeCount = CVPixelBufferGetPlaneCount(pixelBuffer)
        let width = planeCount > 0
            ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetWidth(pixelBuffer)
        let height = planeCount > 0
            ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = planeCount > 0
            ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBytesPerRow(pixelBuffer)
        let baseAddress = planeCount > 0
            ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
            : CVPixelBufferGetBaseAddress(pixelBuffer)
        guard let baseAddress, width > 0, height > 0 else {
            return nil
        }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let rowOffset = (height / 2) * bytesPerRow
        let colOffset = planeCount > 0 ? (width / 2) : (width / 2) * 4
        return bytes[rowOffset + colOffset]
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

extension TestVideoEncoderHelper {
    static func cachedH264KeyframeAndDeltaPayloads() throws -> (keyframe: Data, delta: Data) {
        let pair = try encodeSamplePackets(codec: .h264)
        return (pair.keyframe.payload, pair.delta.payload)
    }

    static func makeVideoWireFrame(
        surfaceRevision: UInt64,
        sequence: UInt64 = 0,
        isKeyframe: Bool = true
    ) throws -> WireFrame {
        let payloads = try cachedH264KeyframeAndDeltaPayloads()
        let packet = try VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: 1_000_000 &+ sequence * 16667,
            codec: .h264,
            isKeyframe: isKeyframe,
            width: 320,
            height: 180,
            payload: isKeyframe ? payloads.keyframe : payloads.delta
        )
        return try WireFrame(channel: .video, payload: packet.encode())
    }

    static func makeDisplaySurfaceWireFrame(
        info: DisplaySurfaceInfo,
        surfaceRevision: UInt64 = 1,
        requestID: UUID? = nil,
        rejection: SurfaceRejectionReason? = nil
    ) throws -> WireFrame {
        let outcome = try SurfaceOutcome(
            requestID: requestID,
            surfaceRevision: surfaceRevision,
            surface: .display(info),
            rejection: rejection
        )
        return try WireFrame(channel: .control, payload: ControlMessage.surfaceChanged(outcome).encode())
    }

    static func makeInitialSurfaceFrames(
        display: DisplayDescriptor,
        surfaceRevision: UInt64 = 1
    ) throws -> [WireFrame] {
        let info = try DisplaySurfaceInfo(
            displayID: display.id,
            isVirtual: false,
            aspect: nil,
            width: display.width,
            height: display.height,
            scaleFactor: display.scaleFactor
        )
        return try [
            makeDisplaySurfaceWireFrame(info: info, surfaceRevision: surfaceRevision),
            makeVideoWireFrame(surfaceRevision: surfaceRevision, sequence: 0, isKeyframe: true)
        ]
    }

    static func makeWelcomeAndInitialSurfaceFrames(
        hostName: String,
        display: DisplayDescriptor,
        inputEnabled: Bool = true,
        features: ProtocolFeatureSet = .v1Baseline
    ) throws -> [WireFrame] {
        let welcomePayload = try ControlMessage.welcome(
            WelcomePayload(
                hostName: hostName,
                displays: [display],
                inputEnabled: inputEnabled,
                features: features
            )
        ).encode()
        return try [WireFrame(channel: .control, payload: welcomePayload)]
            + makeInitialSurfaceFrames(display: display)
    }
}
