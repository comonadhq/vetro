import AVFoundation
import CoreProtocol
import Foundation
import Synchronization

enum ClientAudioDecodeError: Error, Equatable, Sendable {
    case formatUnavailable
    case decodeFailed(Int32)
}

protocol AudioPacketDecoding: Sendable {
    func decode(_ packet: AudioFramePacket) throws -> AVAudioPCMBuffer?
    func reset()
}

@MainActor
protocol AudioOutputSink: AnyObject {
    func play(_ buffer: AVAudioPCMBuffer)
    func stopAndDiscard()
}

private final class OneShotPacketSupply: Sendable {
    private let supplied = Mutex(false)

    func take() -> Bool {
        supplied.withLock { done in
            if done {
                return false
            }
            done = true
            return true
        }
    }
}

final class AudioToolboxOpusDecoder: AudioPacketDecoding, @unchecked Sendable {
    static let sampleRateHz: UInt32 = 48000
    static let channelCount: UInt8 = 2
    static let framesPerPacket: AVAudioFrameCount = 960

    private let lock = Mutex(())
    private var opusFormat: AVAudioFormat?
    private var pcmFormat: AVAudioFormat?
    private var converter: AVAudioConverter?

    init() {
        configureLocked()
    }

    func decode(_ packet: AudioFramePacket) throws -> AVAudioPCMBuffer? {
        guard packet.codec == .opus,
              packet.sampleRateHz == Self.sampleRateHz,
              packet.channelCount == Self.channelCount,
              !packet.payload.isEmpty
        else {
            return nil
        }
        return try lock.withLock { _ in
            if converter == nil {
                configureLocked()
            }
            guard let opusFormat, let pcmFormat, let converter else {
                throw ClientAudioDecodeError.formatUnavailable
            }
            let compressed = AVAudioCompressedBuffer(
                format: opusFormat,
                packetCapacity: 1,
                maximumPacketSize: max(1276, packet.payload.count)
            )
            compressed.packetCount = 1
            compressed.byteLength = UInt32(packet.payload.count)
            packet.payload.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    compressed.data.copyMemory(from: base, byteCount: packet.payload.count)
                }
            }
            compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: 0,
                mDataByteSize: UInt32(packet.payload.count)
            )
            guard let output = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: Self.framesPerPacket) else {
                throw ClientAudioDecodeError.formatUnavailable
            }
            let supply = OneShotPacketSupply()
            var decodeError: NSError?
            let status = converter.convert(to: output, error: &decodeError) { _, outStatus in
                let shouldSupply = supply.take()
                outStatus.pointee = shouldSupply ? .haveData : .noDataNow
                return shouldSupply ? compressed : nil
            }
            if let decodeError {
                throw ClientAudioDecodeError.decodeFailed(Int32(decodeError.code))
            }
            guard status != .error, output.frameLength > 0 else {
                return nil
            }
            return output
        }
    }

    func reset() {
        lock.withLock { _ in
            converter?.reset()
            configureLocked()
        }
    }

    private func configureLocked() {
        var opusDesc = AudioStreamBasicDescription(
            mSampleRate: Double(Self.sampleRateHz),
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: Self.framesPerPacket,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(Self.channelCount),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let opus = AVAudioFormat(streamDescription: &opusDesc),
              let pcm = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: Double(Self.sampleRateHz),
                  channels: AVAudioChannelCount(Self.channelCount),
                  interleaved: false
              ),
              let conv = AVAudioConverter(from: opus, to: pcm)
        else {
            opusFormat = nil
            pcmFormat = nil
            converter = nil
            return
        }
        opusFormat = opus
        pcmFormat = pcm
        converter = conv
    }
}

protocol AudioSessionControlling: Sendable {
    func activate() throws
    func deactivate()
}

struct SystemAudioSessionController: AudioSessionControlling {
    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

final class AudioSessionLifecycle: Sendable {
    private struct State {
        var epoch: UInt64 = 0
        var desiredActive = false
    }

    private let controller: any AudioSessionControlling
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.client.audiosession")
    private let state = Mutex(State())

    init(controller: any AudioSessionControlling = SystemAudioSessionController()) {
        self.controller = controller
    }

    func activate() throws {
        state.withLock { current in
            current.epoch &+= 1
            current.desiredActive = true
        }
        try queue.sync {
            try controller.activate()
        }
    }

    func scheduleDeactivate() {
        let expectedEpoch: UInt64 = state.withLock { current in
            current.epoch &+= 1
            current.desiredActive = false
            return current.epoch
        }
        queue.async { [self] in
            let shouldDeactivate = state.withLock { current in
                current.epoch == expectedEpoch && !current.desiredActive
            }
            guard shouldDeactivate else {
                return
            }
            controller.deactivate()
        }
    }

    func drainForTesting() {
        queue.sync {}
    }
}

@MainActor
final class AVAudioEngineOutputSink: AudioOutputSink {
    private let sessionLifecycle: AudioSessionLifecycle
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var isStarted = false

    init(sessionLifecycle: AudioSessionLifecycle = AudioSessionLifecycle()) {
        self.sessionLifecycle = sessionLifecycle
    }

    func play(_ buffer: AVAudioPCMBuffer) {
        guard ensureEngineStarted(matching: buffer.format), let playerNode else {
            return
        }
        playerNode.scheduleBuffer(buffer)
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func stopAndDiscard() {
        playerNode?.stop()
        playerNode?.reset()
        engine?.pause()
        let wasStarted = isStarted
        isStarted = false
        if wasStarted {
            sessionLifecycle.scheduleDeactivate()
        }
    }

    private func ensureEngineStarted(matching format: AVAudioFormat) -> Bool {
        if isStarted, let engine, engine.isRunning {
            return true
        }
        do {
            try sessionLifecycle.activate()
            let activeEngine = engine ?? AVAudioEngine()
            let activeNode = playerNode ?? AVAudioPlayerNode()
            if engine == nil {
                activeEngine.attach(activeNode)
                activeEngine.connect(activeNode, to: activeEngine.mainMixerNode, format: format)
                engine = activeEngine
                playerNode = activeNode
            }
            if !activeEngine.isRunning {
                try activeEngine.start()
            }
            isStarted = true
            return true
        } catch {
            stopAndDiscard()
            return false
        }
    }
}

@MainActor
final class ClientAudioController {
    private let decoder: any AudioPacketDecoding
    private let sink: any AudioOutputSink

    private(set) var isPlaybackAllowed = false
    private(set) var playedPacketCount = 0
    private(set) var discardedPacketCount = 0

    init(
        decoder: any AudioPacketDecoding = AudioToolboxOpusDecoder(),
        sink: any AudioOutputSink = AVAudioEngineOutputSink()
    ) {
        self.decoder = decoder
        self.sink = sink
    }

    func setPlaybackAllowed(_ allowed: Bool) {
        if !allowed {
            isPlaybackAllowed = false
            sink.stopAndDiscard()
            decoder.reset()
        } else {
            isPlaybackAllowed = true
        }
    }

    func receive(_ packet: AudioFramePacket) {
        guard isPlaybackAllowed,
              packet.codec == .opus,
              packet.sampleRateHz == AudioToolboxOpusDecoder.sampleRateHz,
              packet.channelCount == AudioToolboxOpusDecoder.channelCount,
              let buffer = try? decoder.decode(packet) else {
            discardedPacketCount += 1
            return
        }
        sink.play(buffer)
        playedPacketCount += 1
    }

    func resetForSessionEnd() {
        setPlaybackAllowed(false)
    }
}
