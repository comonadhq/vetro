#if os(macOS)
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation

    /// CoreVideo retains pixel buffers across queues; frames are read-only once delivered to encoding.
    public struct CapturedPixelBuffer: @unchecked Sendable {
        public let rawValue: CVPixelBuffer

        public init(_ pixelBuffer: CVPixelBuffer) {
            rawValue = pixelBuffer
        }

        public var width: Int {
            CVPixelBufferGetWidth(rawValue)
        }

        public var height: Int {
            CVPixelBufferGetHeight(rawValue)
        }
    }

    struct EncodedAnnexBFrame: Sendable {
        let isKeyframe: Bool
        let payload: Data
    }

    enum AnnexBExtractor {
        private static let startCode = Data([0x00, 0x00, 0x00, 0x01])

        static func extract(
            from sampleBuffer: CMSampleBuffer,
            codec: VideoCodec
        ) throws(CaptureError) -> EncodedAnnexBFrame {
            let isKeyframe = isSyncSample(sampleBuffer)
            guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
                throw .encodingFailed(kCMFormatDescriptionError_InvalidParameter)
            }
            var output = Data()
            let nalLengthFieldSize: Int = if isKeyframe {
                try appendParameterSets(
                    from: formatDescription,
                    codec: codec,
                    into: &output
                )
            } else {
                try readNALHeaderLength(from: formatDescription, codec: codec)
            }
            try appendLengthPrefixedNALUs(
                from: sampleBuffer,
                nalLengthFieldSize: nalLengthFieldSize,
                into: &output
            )
            return EncodedAnnexBFrame(isKeyframe: isKeyframe, payload: output)
        }

        private static func isSyncSample(_ sampleBuffer: CMSampleBuffer) -> Bool {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false),
                  CFArrayGetCount(attachments) > 0,
                  let rawDict = CFArrayGetValueAtIndex(attachments, 0)
            else {
                return true
            }
            let dict = Unmanaged<CFDictionary>.fromOpaque(rawDict).takeUnretainedValue() as NSDictionary
            let notSync = dict[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
            return !notSync
        }

        private static func readNALHeaderLength(
            from formatDescription: CMFormatDescription,
            codec: VideoCodec
        ) throws(CaptureError) -> Int {
            var count = 0
            var headerLength: Int32 = 4
            let status: OSStatus = switch codec {
            case .h264:
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    formatDescription,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &count,
                    nalUnitHeaderLengthOut: &headerLength
                )
            case .hevc:
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    formatDescription,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &count,
                    nalUnitHeaderLengthOut: &headerLength
                )
            }
            guard status == noErr, headerLength == 1 || headerLength == 2 || headerLength == 4 else {
                throw .encodingFailed(status == noErr ? -1 : status)
            }
            return Int(headerLength)
        }

        private static func appendParameterSets(
            from formatDescription: CMFormatDescription,
            codec: VideoCodec,
            into output: inout Data
        ) throws(CaptureError) -> Int {
            var count = 0
            var headerLength: Int32 = 4
            let headerStatus: OSStatus = switch codec {
            case .h264:
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    formatDescription,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &count,
                    nalUnitHeaderLengthOut: &headerLength
                )
            case .hevc:
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    formatDescription,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &count,
                    nalUnitHeaderLengthOut: &headerLength
                )
            }
            guard headerStatus == noErr, count > 0 else {
                throw .encodingFailed(headerStatus == noErr ? -1 : headerStatus)
            }
            for index in 0 ..< count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                let status: OSStatus = switch codec {
                case .h264:
                    CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        formatDescription,
                        parameterSetIndex: index,
                        parameterSetPointerOut: &pointer,
                        parameterSetSizeOut: &size,
                        parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil
                    )
                case .hevc:
                    CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                        formatDescription,
                        parameterSetIndex: index,
                        parameterSetPointerOut: &pointer,
                        parameterSetSizeOut: &size,
                        parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil
                    )
                }
                guard status == noErr, let bytes = pointer, size > 0 else {
                    throw .encodingFailed(status == noErr ? -1 : status)
                }
                output.append(startCode)
                output.append(bytes, count: size)
            }
            return Int(headerLength)
        }

        private static func appendLengthPrefixedNALUs(
            from sampleBuffer: CMSampleBuffer,
            nalLengthFieldSize: Int,
            into output: inout Data
        ) throws(CaptureError) {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                throw .encodingFailed(kCMBlockBufferBadLengthParameterErr)
            }
            let totalLength = CMBlockBufferGetDataLength(blockBuffer)
            guard totalLength > 0 else {
                throw .encodingFailed(kCMBlockBufferBadLengthParameterErr)
            }
            var contiguous = Data(count: totalLength)
            let copyStatus = contiguous.withUnsafeMutableBytes { rawBuffer -> OSStatus in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return kCMBlockBufferBadPointerParameterErr
                }
                return CMBlockBufferCopyDataBytes(
                    blockBuffer,
                    atOffset: 0,
                    dataLength: totalLength,
                    destination: baseAddress
                )
            }
            guard copyStatus == kCMBlockBufferNoErr else {
                throw .encodingFailed(copyStatus)
            }

            var offset = 0
            while offset + nalLengthFieldSize <= contiguous.count {
                var nalLength = 0
                for byteIndex in 0 ..< nalLengthFieldSize {
                    nalLength = (nalLength << 8) | Int(contiguous[offset + byteIndex])
                }
                offset += nalLengthFieldSize
                guard nalLength > 0, offset + nalLength <= contiguous.count else {
                    throw .encodingFailed(kCMBlockBufferBadLengthParameterErr)
                }
                output.append(startCode)
                output.append(contiguous[offset ..< (offset + nalLength)])
                offset += nalLength
            }
        }
    }
#endif
