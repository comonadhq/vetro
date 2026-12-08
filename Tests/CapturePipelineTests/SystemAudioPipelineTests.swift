#if os(macOS)
    import AVFoundation
    import CapturePipeline
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing

    private final class OneShotAudioBuffer: @unchecked Sendable {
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

    private actor StubSystemAudioSource: SystemAudioSource {
        private var callback: (@Sendable (CapturedAudioPCM) -> Void)?
        private var startFailure: CaptureError?
        private(set) var startCount = 0
        private(set) var stopCount = 0

        func setStartFailure(_ error: CaptureError?) {
            startFailure = error
        }

        func start(onPCM: @escaping @Sendable (CapturedAudioPCM) -> Void) async throws(CaptureError) {
            startCount += 1
            if let startFailure {
                throw startFailure
            }
            callback = onPCM
        }

        func stop() async {
            stopCount += 1
            callback = nil
        }

        func emit(_ pcm: CapturedAudioPCM) {
            callback?(pcm)
        }

        func captureCallback() -> (@Sendable (CapturedAudioPCM) -> Void)? {
            callback
        }
    }

    private actor PassThroughAudioEncoder: OpusPacketEncoding {
        private var sequence: UInt64 = 0
        private(set) var resetCount = 0

        func encode(_ pcm: CapturedAudioPCM) async throws(CaptureError) -> [AudioFramePacket] {
            let current = sequence
            sequence &+= 1
            do {
                return try [
                    AudioFramePacket(
                        sequence: current,
                        timestampUs: pcm.timestampUs,
                        codec: .opus,
                        sampleRateHz: CapturedAudioPCM.sampleRateHz,
                        channelCount: CapturedAudioPCM.channelCount,
                        payload: Data(pcm.interleavedFloat32.prefix(64))
                    )
                ]
            } catch {
                throw .protocolViolation(error)
            }
        }

        func reset() async {
            resetCount += 1
        }
    }

    @Suite("System Audio Pipeline & Real AudioToolbox Opus Encoder")
    struct SystemAudioPipelineTests {
        @Test("AudioToolboxOpusEncoder encodes 48 kHz stereo 20 ms PCM to valid Opus decodable by AVAudioConverter")
        func realAudioToolboxOpusEncoderRoundTrip() async throws {
            let encoder = try AudioToolboxOpusEncoder()
            let pcm20ms = try makeSinePCM(frameCount: 960, frequencyHz: 440, timestampUs: 1000)
            let partA = try makeSinePCM(frameCount: 480, frequencyHz: 440, timestampUs: 21000)
            let partB = try makeSinePCM(frameCount: 480, frequencyHz: 440, timestampUs: 31000)

            let firstBatch = try await encoder.encode(pcm20ms)
            #expect(firstBatch.count == 1)
            let packet0 = try #require(firstBatch.first)
            #expect(packet0.codec == .opus)
            #expect(packet0.sampleRateHz == 48000)
            #expect(packet0.channelCount == 2)
            #expect(packet0.sequence == 0)
            #expect(!packet0.payload.isEmpty)

            let partialBatch = try await encoder.encode(partA)
            #expect(partialBatch.isEmpty)
            let secondBatch = try await encoder.encode(partB)
            #expect(secondBatch.count == 1)
            #expect(secondBatch.first?.sequence == 1)

            let decodedFrames = try decodeOpusPacketWithAVAudioConverter(packet0.payload)
            #expect(decodedFrames > 0)

            await encoder.reset()
            let afterReset = try await encoder.encode(pcm20ms)
            #expect(afterReset.count == 1)
            #expect(afterReset.first?.sequence == 0)
        }

        @Test("SystemAudioPipeline gates capture by foreground demand and fences stale PCM after stop")
        func pipelineDemandAndEpochFencing() async throws {
            let source = StubSystemAudioSource()
            let encoder = PassThroughAudioEncoder()
            let received = Mutex<[AudioFramePacket]>([])
            let pipeline = SystemAudioPipeline(source: source, encoder: encoder) { packet in
                received.withLock { $0.append(packet) }
            }

            let initial = await pipeline.apply(AudioCaptureDemand(requested: false, clientActivity: .foreground))
            #expect(initial == .silent(.notRequested))
            #expect(await source.startCount == 0)

            let bg = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .background))
            #expect(bg == .silent(.clientInactive))
            #expect(await source.startCount == 0)

            let locked = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .privacyLocked))
            #expect(locked == .silent(.clientInactive))
            #expect(await source.startCount == 0)

            let streaming = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .foreground))
            #expect(streaming == .streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2))
            #expect(await source.startCount == 1)

            let capturedCallback = try #require(await source.captureCallback())
            let pcm = try makeSinePCM(frameCount: 960, frequencyHz: 880, timestampUs: 5000)
            capturedCallback(pcm)
            let arrived = await waitUntilAudioCondition { received.withLock { $0.count == 1 } }
            #expect(arrived)

            let stopped = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .privacyLocked))
            #expect(stopped == .silent(.clientInactive))
            #expect(await source.stopCount == 1)

            capturedCallback(pcm)
            try await Task.sleep(for: .milliseconds(30))
            #expect(received.withLock { $0.count == 1 })
        }

        @Test("SystemAudioPipeline maps permission denial and capture errors to AudioSilenceReason")
        func pipelineMapsCaptureErrors() async {
            let source = StubSystemAudioSource()
            let encoder = PassThroughAudioEncoder()
            let pipeline = SystemAudioPipeline(source: source, encoder: encoder) { _ in }

            await source.setStartFailure(.screenRecordingPermissionDenied)
            let denied = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .foreground))
            #expect(denied == .silent(.permissionDenied))

            await source.setStartFailure(.streamFailed("audio unit unavailable"))
            let failed = await pipeline.apply(AudioCaptureDemand(requested: true, clientActivity: .foreground))
            #expect(failed == .silent(.captureUnavailable))
        }

        private func makeSinePCM(frameCount: Int, frequencyHz: Double, timestampUs: UInt64) throws -> CapturedAudioPCM {
            var samples = [Float32](repeating: 0, count: frameCount * 2)
            for index in 0 ..< frameCount {
                let sample = Float32(0.25 * sin(2.0 * .pi * frequencyHz * Double(index) / 48000.0))
                samples[index * 2] = sample
                samples[index * 2 + 1] = sample
            }
            let data = samples.withUnsafeBytes { Data($0) }
            return try CapturedAudioPCM(interleavedFloat32: data, timestampUs: timestampUs)
        }

        private func decodeOpusPacketWithAVAudioConverter(_ payload: Data) throws -> Int {
            var opusDesc = AudioStreamBasicDescription(
                mSampleRate: 48000,
                mFormatID: kAudioFormatOpus,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: 960,
                mBytesPerFrame: 0,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 0,
                mReserved: 0
            )
            let opusFormat = try #require(AVAudioFormat(streamDescription: &opusDesc))
            let pcmFormat = try #require(
                AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)
            )
            let converter = try #require(AVAudioConverter(from: opusFormat, to: pcmFormat))
            let compressed = AVAudioCompressedBuffer(
                format: opusFormat,
                packetCapacity: 1,
                maximumPacketSize: max(1276, payload.count)
            )
            compressed.packetCount = 1
            compressed.byteLength = UInt32(payload.count)
            payload.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    compressed.data.copyMemory(from: base, byteCount: payload.count)
                }
            }
            compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: 0,
                mDataByteSize: UInt32(payload.count)
            )
            let pcmOut = try #require(AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: 960))
            let supply = OneShotAudioBuffer(compressed)
            var decodeError: NSError?
            _ = converter.convert(to: pcmOut, error: &decodeError) { _, status in
                guard let next = supply.take() else {
                    status.pointee = .noDataNow
                    return nil
                }
                status.pointee = .haveData
                return next
            }
            #expect(decodeError == nil)
            return Int(pcmOut.frameLength)
        }

        private func waitUntilAudioCondition(
            timeout: Duration = .seconds(2),
            condition: @escaping @Sendable () -> Bool
        ) async -> Bool {
            let deadline = ContinuousClock.now + timeout
            while ContinuousClock.now < deadline {
                if condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return condition()
        }
    }
#endif
