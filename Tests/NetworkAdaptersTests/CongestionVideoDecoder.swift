import CoreMedia
import CoreProtocol
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox

struct DecodedVideoPicture: Equatable, Sendable {
    let sequence: UInt64
    let width: Int
    let height: Int
}

final class CongestionVideoTracker: Sendable {
    private struct RecordedKeyframe: Sendable {
        let packet: VideoFramePacket
        let isPostGap: Bool
    }

    private struct State {
        var lastSequence: UInt64?
        var sawSequenceGap = false
        var pendingKeyframes: [RecordedKeyframe] = []
        var decodedInitialKeyframes = 0
        var decodedPostGapPictures: [DecodedVideoPicture] = []
        var decodeFailures = 0
    }

    struct Snapshot: Equatable, Sendable {
        let sawSequenceGap: Bool
        let decodedInitialKeyframes: Int
        let decodedPostGapPictures: [DecodedVideoPicture]
        let decodeFailures: Int
    }

    private let state = Mutex(State())

    func observe(_ packet: VideoFramePacket) {
        state.withLock { current in
            if let previous = current.lastSequence, packet.sequence > previous &+ 1 {
                current.sawSequenceGap = true
            }
            current.lastSequence = packet.sequence
            guard packet.isKeyframe else {
                return
            }
            let isPostGap = current.sawSequenceGap && packet.sequence > 0
            current.pendingKeyframes.append(RecordedKeyframe(packet: packet, isPostGap: isPostGap))
        }
    }

    func decodePendingAndSnapshot() -> Snapshot {
        let batch = state.withLock { current -> [RecordedKeyframe] in
            let drained = current.pendingKeyframes
            current.pendingKeyframes.removeAll(keepingCapacity: true)
            return drained
        }
        for entry in batch {
            let decoded = CongestionVideoDecoder.decodeKeyframe(entry.packet)
            state.withLock { current in
                guard let decoded else {
                    current.decodeFailures += 1
                    return
                }
                if entry.isPostGap {
                    current.decodedPostGapPictures.append(decoded)
                } else {
                    current.decodedInitialKeyframes += 1
                }
            }
        }
        return snapshot()
    }

    func snapshot() -> Snapshot {
        state.withLock { current in
            Snapshot(
                sawSequenceGap: current.sawSequenceGap,
                decodedInitialKeyframes: current.decodedInitialKeyframes,
                decodedPostGapPictures: current.decodedPostGapPictures,
                decodeFailures: current.decodeFailures
            )
        }
    }
}

enum CongestionVideoDecoder {
    static func decodeKeyframe(_ packet: VideoFramePacket) -> DecodedVideoPicture? {
        guard packet.isKeyframe else {
            return nil
        }
        let nalUnits = extractNALUnits(from: packet.payload)
        let (parameterSets, sliceNALUs) = partitionNALUnits(nalUnits, codec: packet.codec)
        guard !parameterSets.isEmpty, !sliceNALUs.isEmpty,
              let formatDescription = makeFormatDescription(parameterSets: parameterSets, codec: packet.codec),
              let sampleBuffer = makeSampleBuffer(
                  sliceNALUs: sliceNALUs,
                  formatDescription: formatDescription,
                  timestampUs: packet.timestampUs
              )
        else {
            return nil
        }
        return decodeSampleBuffer(
            sampleBuffer,
            formatDescription: formatDescription,
            packet: packet
        )
    }
}

private extension CongestionVideoDecoder {
    static func decodeSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        formatDescription: CMVideoFormatDescription,
        packet: VideoFramePacket
    ) -> DecodedVideoPicture? {
        let pixelAttributes: CFDictionary = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA
        ] as CFDictionary
        var sessionOut: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: nil,
            imageBufferAttributes: pixelAttributes,
            outputCallback: nil,
            decompressionSessionOut: &sessionOut
        )
        guard createStatus == noErr, let session = sessionOut else {
            return nil
        }
        defer { VTDecompressionSessionInvalidate(session) }

        let result = Mutex<DecodedVideoPicture?>(nil)
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: nil
        ) { status, infoFlags, imageBuffer, _, _ in
            guard status == noErr,
                  !infoFlags.contains(.frameDropped),
                  let imageBuffer
            else {
                return
            }
            let width = CVPixelBufferGetWidth(imageBuffer)
            let height = CVPixelBufferGetHeight(imageBuffer)
            guard width == Int(packet.width), height == Int(packet.height) else {
                return
            }
            result.withLock {
                $0 = DecodedVideoPicture(sequence: packet.sequence, width: width, height: height)
            }
        }
        guard decodeStatus == noErr else {
            return nil
        }
        _ = VTDecompressionSessionWaitForAsynchronousFrames(session)
        return result.withLock { $0 }
    }

    static func extractNALUnits(from payload: Data) -> [Data] {
        let bytes = [UInt8](payload)
        let count = bytes.count
        var units: [Data] = []
        var index = 0
        var nalStart: Int?

        while index < count {
            if let startCodeLen = startCodeLength(in: bytes, at: index) {
                if let currentStart = nalStart, currentStart < index {
                    units.append(Data(bytes[currentStart ..< index]))
                }
                index += startCodeLen
                nalStart = index
            } else {
                index += 1
            }
        }
        if let currentStart = nalStart, currentStart < count {
            units.append(Data(bytes[currentStart ..< count]))
        }
        return units
    }

    static func startCodeLength(in bytes: [UInt8], at index: Int) -> Int? {
        let remaining = bytes.count - index
        if remaining >= 4,
           bytes[index] == 0x00,
           bytes[index + 1] == 0x00,
           bytes[index + 2] == 0x00,
           bytes[index + 3] == 0x01 {
            return 4
        }
        if remaining >= 3,
           bytes[index] == 0x00,
           bytes[index + 1] == 0x00,
           bytes[index + 2] == 0x01 {
            return 3
        }
        return nil
    }

    static func partitionNALUnits(
        _ nalUnits: [Data],
        codec: VideoCodec
    ) -> (parameterSets: [Data], sliceNALUs: [Data]) {
        var parameterSets: [Data] = []
        var sliceNALUs: [Data] = []
        for unit in nalUnits {
            guard let firstByte = unit.first else {
                continue
            }
            let isParamSet: Bool = switch codec {
            case .h264:
                (firstByte & 0x1F) == 7 || (firstByte & 0x1F) == 8
            case .hevc:
                ((firstByte >> 1) & 0x3F) == 32
                    || ((firstByte >> 1) & 0x3F) == 33
                    || ((firstByte >> 1) & 0x3F) == 34
            }
            if isParamSet {
                parameterSets.append(unit)
            } else {
                sliceNALUs.append(unit)
            }
        }
        return (parameterSets, sliceNALUs)
    }

    static func makeFormatDescription(
        parameterSets: [Data],
        codec: VideoCodec
    ) -> CMVideoFormatDescription? {
        var formatOut: CMVideoFormatDescription?
        let status = withParameterSetPointers(parameterSets) { pointers, sizes in
            switch codec {
            case .h264:
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: pointers.count,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &formatOut
                )
            case .hevc:
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: pointers.count,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    extensions: nil,
                    formatDescriptionOut: &formatOut
                )
            }
        }
        guard status == noErr else {
            return nil
        }
        return formatOut
    }

    static func withParameterSetPointers(
        _ parameterSets: [Data],
        index: Int = 0,
        pointers: [UnsafePointer<UInt8>] = [],
        sizes: [Int] = [],
        body: ([UnsafePointer<UInt8>], [Int]) -> OSStatus
    ) -> OSStatus {
        guard index < parameterSets.count else {
            return body(pointers, sizes)
        }
        return parameterSets[index].withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                return kCMFormatDescriptionError_InvalidParameter
            }
            return withParameterSetPointers(
                parameterSets,
                index: index + 1,
                pointers: pointers + [baseAddress],
                sizes: sizes + [rawBuffer.count],
                body: body
            )
        }
    }

    static func makeSampleBuffer(
        sliceNALUs: [Data],
        formatDescription: CMVideoFormatDescription,
        timestampUs: UInt64
    ) -> CMSampleBuffer? {
        guard let signedTimestamp = Int64(exactly: timestampUs) else {
            return nil
        }
        let avccData = makeLengthPrefixedData(from: sliceNALUs)
        guard let blockBuffer = makeBlockBuffer(from: avccData) else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(value: signedTimestamp, timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleSizes = [avccData.count]
        var sampleOut: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSizes,
            sampleBufferOut: &sampleOut
        )
        guard status == noErr else {
            return nil
        }
        return sampleOut
    }

    static func makeLengthPrefixedData(from nalUnits: [Data]) -> Data {
        var output = Data()
        output.reserveCapacity(nalUnits.reduce(0) { $0 + 4 + $1.count })
        for unit in nalUnits {
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
            output.append(unit)
        }
        return output
    }

    static func makeBlockBuffer(from data: Data) -> CMBlockBuffer? {
        var blockOut: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockOut
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer = blockOut else {
            return nil
        }
        let replaceStatus = data.withUnsafeBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else {
                return kCMBlockBufferBadPointerParameterErr
            }
            return CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        return replaceStatus == kCMBlockBufferNoErr ? blockBuffer : nil
    }
}
