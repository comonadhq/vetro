#if os(macOS)
    import CoreProtocol
    import Foundation
    import Synchronization

    public struct AudioCaptureDemand: Equatable, Sendable {
        public let requested: Bool
        public let clientActivity: ClientActivity

        public init(requested: Bool, clientActivity: ClientActivity) {
            self.requested = requested
            self.clientActivity = clientActivity
        }

        public var streamState: AudioStreamState {
            guard requested else {
                return .silent(.notRequested)
            }
            guard clientActivity == .foreground else {
                return .silent(.clientInactive)
            }
            return .streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2)
        }
    }

    public struct CapturedAudioPCM: Sendable {
        public static let sampleRateHz: UInt32 = 48000
        public static let channelCount: UInt8 = 2
        public static let frameByteCount = Int(channelCount) * MemoryLayout<Float32>.size

        public let interleavedFloat32: Data
        public let timestampUs: UInt64

        public init(interleavedFloat32: Data, timestampUs: UInt64) throws(ProtocolError) {
            guard !interleavedFloat32.isEmpty, interleavedFloat32.count.isMultiple(of: Self.frameByteCount) else {
                throw .valueOutOfRange("audio PCM")
            }
            self.interleavedFloat32 = interleavedFloat32
            self.timestampUs = timestampUs
        }
    }

    public protocol SystemAudioSource: Sendable {
        func start(onPCM: @escaping @Sendable (CapturedAudioPCM) -> Void) async throws(CaptureError)
        func stop() async
    }

    public protocol OpusPacketEncoding: Sendable {
        func encode(_ pcm: CapturedAudioPCM) async throws(CaptureError) -> [AudioFramePacket]
        func reset() async
    }

    private final class AudioEpochGate: Sendable {
        private let value = Mutex<UInt64>(0)

        func set(_ epoch: UInt64) {
            value.withLock { $0 = epoch }
        }

        func matches(_ epoch: UInt64) -> Bool {
            value.withLock { $0 == epoch }
        }
    }

    public actor SystemAudioPipeline {
        public typealias PacketSink = @Sendable (AudioFramePacket) async -> Void

        private let source: any SystemAudioSource
        private let encoder: any OpusPacketEncoding
        private let sink: PacketSink
        private let liveEpoch = AudioEpochGate()

        private var activeEpoch: UInt64 = 0
        private var isRunning = false
        private var pcmContinuation: AsyncStream<CapturedAudioPCM>.Continuation?
        private var encodeTask: Task<Void, Never>?
        private var currentState: AudioStreamState = .silent(.notRequested)

        public init(source: any SystemAudioSource, encoder: any OpusPacketEncoding, sink: @escaping PacketSink) {
            self.source = source
            self.encoder = encoder
            self.sink = sink
        }

        public func apply(_ demand: AudioCaptureDemand) async -> AudioStreamState {
            let desired = demand.streamState
            guard case .streaming = desired else {
                await stopInternal()
                currentState = desired
                return desired
            }
            if isRunning, case .streaming = currentState {
                return currentState
            }
            await stopInternal()
            let epoch = advanceEpoch()
            let (stream, continuation) = AsyncStream<CapturedAudioPCM>.makeStream(bufferingPolicy: .bufferingNewest(8))
            pcmContinuation = continuation
            let epochBox = liveEpoch
            do throws(CaptureError) {
                try await source.start { pcm in
                    if epochBox.matches(epoch) {
                        continuation.yield(pcm)
                    }
                }
            } catch {
                guard activeEpoch == epoch else {
                    return currentState
                }
                continuation.finish()
                pcmContinuation = nil
                let mapped: AudioStreamState = switch error {
                case .screenRecordingPermissionDenied:
                    .silent(.permissionDenied)
                default:
                    .silent(.captureUnavailable)
                }
                currentState = mapped
                return mapped
            }
            guard activeEpoch == epoch else {
                continuation.finish()
                await source.stop()
                return currentState
            }
            isRunning = true
            currentState = desired
            encodeTask = Task { [weak self] in
                await self?.runEncodeLoop(stream: stream, epoch: epoch)
            }
            return desired
        }

        public func stop() async {
            await stopInternal()
            currentState = .silent(.notRequested)
        }

        private func stopInternal() async {
            _ = advanceEpoch()
            let wasRunning = isRunning || pcmContinuation != nil || encodeTask != nil
            isRunning = false
            pcmContinuation?.finish()
            pcmContinuation = nil
            encodeTask?.cancel()
            encodeTask = nil
            guard wasRunning else {
                return
            }
            await source.stop()
            await encoder.reset()
        }

        private func advanceEpoch() -> UInt64 {
            activeEpoch &+= 1
            let epoch = activeEpoch
            liveEpoch.set(epoch)
            return epoch
        }

        private func runEncodeLoop(stream: AsyncStream<CapturedAudioPCM>, epoch: UInt64) async {
            for await pcm in stream {
                guard !Task.isCancelled, activeEpoch == epoch else {
                    break
                }
                guard let packets = try? await encoder.encode(pcm) else {
                    continue
                }
                for packet in packets {
                    guard !Task.isCancelled, activeEpoch == epoch else {
                        return
                    }
                    await sink(packet)
                }
            }
        }
    }
#endif
