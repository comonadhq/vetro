#if os(macOS)
    import AVFoundation
    import CoreProtocol
    import Foundation
    import Synchronization

    private final class OneShotAudioSupply: @unchecked Sendable {
        private let lock = Mutex(())
        private var buffer: AVAudioBuffer?

        init(_ buffer: AVAudioBuffer) {
            self.buffer = buffer
        }

        func take() -> AVAudioBuffer? {
            lock.withLock { _ in
                let value = buffer
                buffer = nil
                return value
            }
        }
    }

    public actor AudioToolboxOpusEncoder: OpusPacketEncoding {
        public static let sampleRateHz: UInt32 = 48000
        public static let channelCount: UInt8 = 2
        public static let framesPerPacket = 960
        public static let packetDurationUs: UInt64 = 20000
        public static let defaultBitrateBps = 64000

        private static let packetByteCount = framesPerPacket * CapturedAudioPCM.frameByteCount

        private let pcmFormat: AVAudioFormat
        private let opusFormat: AVAudioFormat
        private var converter: AVAudioConverter
        private let maxPacketSize: Int
        private let bitrateBps: Int

        private var pendingPCM = Data()
        private var nextTimestampUs: UInt64?
        private var sequence: UInt64 = 0

        public init(bitrateBps: Int = defaultBitrateBps) throws(CaptureError) {
            guard bitrateBps >= 16000, bitrateBps <= 256_000 else {
                throw .invalidBitrate(bitrateBps)
            }
            guard let pcmFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Double(Self.sampleRateHz),
                channels: AVAudioChannelCount(Self.channelCount),
                interleaved: true
            ) else {
                throw .encoderSetupFailed(-1)
            }
            var opusDesc = AudioStreamBasicDescription(
                mSampleRate: Double(Self.sampleRateHz),
                mFormatID: kAudioFormatOpus,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: UInt32(Self.framesPerPacket),
                mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(Self.channelCount),
                mBitsPerChannel: 0,
                mReserved: 0
            )
            guard let opusFormat = AVAudioFormat(streamDescription: &opusDesc) else {
                throw .encoderSetupFailed(-2)
            }
            let converter = try Self.makeConverter(from: pcmFormat, to: opusFormat, bitrateBps: bitrateBps)
            self.pcmFormat = pcmFormat
            self.opusFormat = opusFormat
            self.converter = converter
            maxPacketSize = max(1276, converter.maximumOutputPacketSize)
            self.bitrateBps = bitrateBps
        }

        public func encode(_ pcm: CapturedAudioPCM) async throws(CaptureError) -> [AudioFramePacket] {
            if pendingPCM.isEmpty {
                nextTimestampUs = pcm.timestampUs
            }
            pendingPCM.append(pcm.interleavedFloat32)

            var packets: [AudioFramePacket] = []
            while pendingPCM.count >= Self.packetByteCount {
                let slice = Data(pendingPCM.prefix(Self.packetByteCount))
                pendingPCM.removeFirst(Self.packetByteCount)
                let timestamp = nextTimestampUs ?? pcm.timestampUs
                nextTimestampUs = timestamp &+ Self.packetDurationUs

                let encodedPayload = try encodeSingleFrame(slice)
                let currentSeq = sequence
                sequence &+= 1
                do {
                    let packet = try AudioFramePacket(
                        sequence: currentSeq,
                        timestampUs: timestamp,
                        codec: .opus,
                        sampleRateHz: Self.sampleRateHz,
                        channelCount: Self.channelCount,
                        payload: encodedPayload
                    )
                    packets.append(packet)
                } catch {
                    throw .protocolViolation(error)
                }
            }
            return packets
        }

        public func reset() async {
            pendingPCM.removeAll(keepingCapacity: false)
            nextTimestampUs = nil
            sequence = 0
            converter.reset()
            if let fresh = try? Self.makeConverter(from: pcmFormat, to: opusFormat, bitrateBps: bitrateBps) {
                converter = fresh
            }
        }

        private func encodeSingleFrame(_ interleavedBytes: Data) throws(CaptureError) -> Data {
            guard let inputBuffer = AVAudioPCMBuffer(
                pcmFormat: pcmFormat,
                frameCapacity: AVAudioFrameCount(Self.framesPerPacket)
            ) else {
                throw .encodingFailed(-1)
            }
            inputBuffer.frameLength = AVAudioFrameCount(Self.framesPerPacket)
            guard let audioBuffer = inputBuffer.audioBufferList.pointee.mBuffers.mData else {
                throw .encodingFailed(-2)
            }
            interleavedBytes.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    audioBuffer.copyMemory(from: base, byteCount: Self.packetByteCount)
                }
            }
            let outputBuffer = AVAudioCompressedBuffer(
                format: opusFormat,
                packetCapacity: 1,
                maximumPacketSize: maxPacketSize
            )
            let supply = OneShotAudioSupply(inputBuffer)
            var convertError: NSError?
            let status = converter.convert(to: outputBuffer, error: &convertError) { _, outStatus in
                guard let next = supply.take() else {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return next
            }
            if let convertError {
                throw .encodingFailed(Int32(convertError.code))
            }
            guard status != .error, outputBuffer.packetCount > 0 else {
                throw .encodingFailed(-3)
            }
            let byteCount = if let packetDesc = outputBuffer.packetDescriptions?.pointee {
                Int(packetDesc.mDataByteSize)
            } else {
                Int(outputBuffer.byteLength)
            }
            guard byteCount > 0 else {
                throw .encodingFailed(-4)
            }
            return Data(bytes: outputBuffer.data, count: byteCount)
        }

        private static func makeConverter(
            from pcmFormat: AVAudioFormat,
            to opusFormat: AVAudioFormat,
            bitrateBps: Int
        ) throws(CaptureError) -> AVAudioConverter {
            guard let converter = AVAudioConverter(from: pcmFormat, to: opusFormat) else {
                throw .encoderSetupFailed(-3)
            }
            converter.bitRate = bitrateBps
            return converter
        }
    }
#endif
