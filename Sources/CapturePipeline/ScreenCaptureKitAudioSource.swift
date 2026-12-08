#if os(macOS)
    import AudioToolbox
    import CoreMedia
    import CoreProtocol
    import Foundation
    import ScreenCaptureKit

    private final class SystemAudioStreamDelegate: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        private let onPCM: @Sendable (CapturedAudioPCM) -> Void

        init(onPCM: @escaping @Sendable (CapturedAudioPCM) -> Void) {
            self.onPCM = onPCM
        }

        func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .audio, CMSampleBufferIsValid(sampleBuffer),
                  let pcm = Self.extractInterleavedFloat32(from: sampleBuffer) else {
                return
            }
            onPCM(pcm)
        }

        private static func extractInterleavedFloat32(from sampleBuffer: CMSampleBuffer) -> CapturedAudioPCM? {
            guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
                  let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
            else {
                return nil
            }
            let asbd = asbdPtr.pointee
            let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
            guard frameCount > 0,
                  asbd.mFormatID == kAudioFormatLinearPCM,
                  (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
                  asbd.mBitsPerChannel == 32
            else {
                return nil
            }
            var bufferListSize = 0
            let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                sampleBuffer,
                bufferListSizeNeededOut: &bufferListSize,
                bufferListOut: nil,
                bufferListSize: 0,
                blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil,
                flags: 0,
                blockBufferOut: nil
            )
            guard sizeStatus == noErr, bufferListSize > 0 else {
                return nil
            }
            let rawStorage = UnsafeMutableRawPointer.allocate(
                byteCount: bufferListSize,
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            defer { rawStorage.deallocate() }
            let listPtr = rawStorage.bindMemory(to: AudioBufferList.self, capacity: 1)
            var blockBuffer: CMBlockBuffer?
            let fetchStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                sampleBuffer,
                bufferListSizeNeededOut: nil,
                bufferListOut: listPtr,
                bufferListSize: bufferListSize,
                blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil,
                flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
                blockBufferOut: &blockBuffer
            )
            guard fetchStatus == noErr else {
                return nil
            }
            let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
            guard let interleaved = Self.interleaveFloat32(buffers: buffers, frameCount: frameCount, asbd: asbd) else {
                return nil
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let seconds = pts.seconds.isFinite && pts.seconds >= 0 ? pts.seconds : 0
            let timestampUs = UInt64(seconds * 1_000_000)
            return try? CapturedAudioPCM(interleavedFloat32: interleaved, timestampUs: timestampUs)
        }

        private static func interleaveFloat32(
            buffers: UnsafeMutableAudioBufferListPointer,
            frameCount: Int,
            asbd: AudioStreamBasicDescription
        ) -> Data? {
            let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
            let floatSize = MemoryLayout<Float32>.size
            if !isNonInterleaved {
                guard let first = buffers.first, let dataPtr = first.mData else {
                    return nil
                }
                if asbd.mChannelsPerFrame == 2 {
                    let expectedBytes = frameCount * 2 * floatSize
                    guard Int(first.mDataByteSize) >= expectedBytes else { return nil }
                    return Data(bytes: dataPtr, count: expectedBytes)
                }
                if asbd.mChannelsPerFrame == 1 {
                    guard Int(first.mDataByteSize) >= frameCount * floatSize else { return nil }
                    let mono = dataPtr.assumingMemoryBound(to: Float32.self)
                    var stereo = [Float32](repeating: 0, count: frameCount * 2)
                    for index in 0 ..< frameCount {
                        stereo[index * 2] = mono[index]
                        stereo[index * 2 + 1] = mono[index]
                    }
                    return stereo.withUnsafeBytes { Data($0) }
                }
                return nil
            }
            guard !buffers.isEmpty, let leftPtr = buffers[0].mData else {
                return nil
            }
            let rightBuffer = buffers.count >= 2 ? buffers[1] : buffers[0]
            guard let rightPtr = rightBuffer.mData,
                  Int(buffers[0].mDataByteSize) >= frameCount * floatSize,
                  Int(rightBuffer.mDataByteSize) >= frameCount * floatSize
            else {
                return nil
            }
            let left = leftPtr.assumingMemoryBound(to: Float32.self)
            let right = rightPtr.assumingMemoryBound(to: Float32.self)
            var stereo = [Float32](repeating: 0, count: frameCount * 2)
            for index in 0 ..< frameCount {
                stereo[index * 2] = left[index]
                stereo[index * 2 + 1] = right[index]
            }
            return stereo.withUnsafeBytes { Data($0) }
        }
    }

    public actor ScreenCaptureKitAudioSource: SystemAudioSource {
        private let sampleQueue = DispatchQueue(label: "uk.co.comonad.vetro.capture.audio", qos: .userInteractive)
        private var activeStream: SCStream?
        private var activeDelegate: SystemAudioStreamDelegate?
        private var generation: UInt64 = 0

        public init() {}

        public func start(onPCM: @escaping @Sendable (CapturedAudioPCM) -> Void) async throws(CaptureError) {
            await stop()
            generation &+= 1
            let expectedGeneration = generation
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            } catch {
                throw Self.mapError(error)
            }
            guard generation == expectedGeneration else {
                throw .encoderInvalidated
            }
            guard let display = content.displays.first else {
                throw .noDisplaysAvailable
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = Int(CapturedAudioPCM.sampleRateHz)
            config.channelCount = Int(CapturedAudioPCM.channelCount)

            let delegate = SystemAudioStreamDelegate(onPCM: onPCM)
            let stream = SCStream(filter: filter, configuration: config, delegate: delegate)
            do {
                try stream.addStreamOutput(delegate, type: .audio, sampleHandlerQueue: sampleQueue)
                try await stream.startCapture()
            } catch {
                throw Self.mapError(error)
            }
            guard generation == expectedGeneration else {
                try? await stream.stopCapture()
                throw .encoderInvalidated
            }
            activeDelegate = delegate
            activeStream = stream
        }

        public func stop() async {
            generation &+= 1
            let stream = activeStream
            activeStream = nil
            activeDelegate = nil
            if let stream {
                try? await stream.stopCapture()
            }
        }

        private static func mapError(_ error: any Error) -> CaptureError {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain,
               nsError.code == SCStreamError.userDeclined.rawValue {
                return .screenRecordingPermissionDenied
            }
            return .streamFailed(error.localizedDescription)
        }
    }
#endif
