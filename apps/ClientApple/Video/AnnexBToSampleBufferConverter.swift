import CoreMedia
import CoreProtocol
import Foundation

enum VideoDecodeError: Error, Equatable, Sendable {
    case emptyPayload
    case missingParameterSets
    case invalidTimestamp
    case formatDescriptionFailed(OSStatus)
    case blockBufferFailed(OSStatus)
    case sampleBufferFailed(OSStatus)
}

typealias ReadyVideoSample = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>

final class AnnexBToSampleBufferConverter {
    private var formatDescription: CMVideoFormatDescription?
    private var activeCodec: VideoCodec?

    func reset() {
        formatDescription = nil
        activeCodec = nil
    }

    func convert(_ packet: VideoFramePacket) throws(VideoDecodeError) -> ReadyVideoSample {
        let nalUnits = Self.extractNALUnits(from: packet.payload)
        guard !nalUnits.isEmpty else {
            throw .emptyPayload
        }

        if activeCodec != packet.codec {
            reset()
            activeCodec = packet.codec
        }

        let (parameterSets, sliceNALUs) = Self.partitionNALUnits(nalUnits, codec: packet.codec)
        if !parameterSets.isEmpty {
            formatDescription = try Self.makeFormatDescription(
                parameterSets: parameterSets,
                codec: packet.codec
            )
        }

        guard let activeFormat = formatDescription else {
            throw .missingParameterSets
        }
        guard !sliceNALUs.isEmpty else {
            throw .emptyPayload
        }

        let avccData = Self.makeLengthPrefixedData(from: sliceNALUs)
        let blockBuffer = try Self.makeBlockBuffer(from: avccData)
        return try Self.makeSampleBuffer(
            blockBuffer: blockBuffer,
            formatDescription: activeFormat,
            byteCount: avccData.count,
            timestampUs: packet.timestampUs,
            isKeyframe: packet.isKeyframe
        )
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

    private static func startCodeLength(in bytes: [UInt8], at index: Int) -> Int? {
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

    private static func partitionNALUnits(
        _ nalUnits: [Data],
        codec: VideoCodec
    ) -> (parameterSets: [Data], sliceNALUs: [Data]) {
        var parameterSets: [Data] = []
        var sliceNALUs: [Data] = []
        for unit in nalUnits {
            guard let firstByte = unit.first else {
                continue
            }
            if isParameterSet(firstByte: firstByte, codec: codec) {
                parameterSets.append(unit)
            } else {
                sliceNALUs.append(unit)
            }
        }
        return (parameterSets, sliceNALUs)
    }

    private static func isParameterSet(firstByte: UInt8, codec: VideoCodec) -> Bool {
        switch codec {
        case .h264:
            let nalType = firstByte & 0x1F
            return nalType == 7 || nalType == 8
        case .hevc:
            let nalType = (firstByte >> 1) & 0x3F
            return nalType == 32 || nalType == 33 || nalType == 34
        }
    }

    private static func makeFormatDescription(
        parameterSets: [Data],
        codec: VideoCodec
    ) throws(VideoDecodeError) -> CMVideoFormatDescription {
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
        guard status == noErr, let created = formatOut else {
            throw .formatDescriptionFailed(status == noErr ? -1 : status)
        }
        return created
    }

    private static func withParameterSetPointers(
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

    private static func makeLengthPrefixedData(from nalUnits: [Data]) -> Data {
        let totalSize = nalUnits.reduce(0) { $0 + 4 + $1.count }
        var output = Data()
        output.reserveCapacity(totalSize)
        for unit in nalUnits {
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
            output.append(unit)
        }
        return output
    }

    private static func makeBlockBuffer(from data: Data) throws(VideoDecodeError) -> sending CMBlockBuffer {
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
            throw .blockBufferFailed(createStatus == kCMBlockBufferNoErr ? -1 : createStatus)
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
        guard replaceStatus == kCMBlockBufferNoErr else {
            throw .blockBufferFailed(replaceStatus)
        }
        return blockBuffer
    }

    private static func makeSampleBuffer(
        blockBuffer: sending CMBlockBuffer,
        formatDescription: CMVideoFormatDescription,
        byteCount: Int,
        timestampUs: UInt64,
        isKeyframe: Bool
    ) throws(VideoDecodeError) -> ReadyVideoSample {
        guard let signedTimestamp = Int64(exactly: timestampUs) else {
            throw .invalidTimestamp
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(value: signedTimestamp, timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleSizes = [byteCount]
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
        guard status == noErr, let sampleBuffer = sampleOut else {
            throw .sampleBufferFailed(status == noErr ? -1 : status)
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0,
           let rawDict = CFArrayGetValueAtIndex(attachments, 0) {
            let dict = unsafeBitCast(rawDict, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
            if !isKeyframe {
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                )
            }
        }
        return ReadyVideoSample(unsafeBuffer: sampleBuffer)
    }
}
