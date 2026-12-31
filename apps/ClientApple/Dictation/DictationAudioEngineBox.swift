import AVFoundation
import Foundation
import Speech
import Synchronization

private final class OneShotDictationAudioBox: @unchecked Sendable {
    private let lock = Mutex(())
    private var buffer: AVAudioBuffer?

    init(_ buffer: AVAudioBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioBuffer? {
        lock.withLock { _ in
            let current = buffer
            buffer = nil
            return current
        }
    }
}

private final class PCMToAnalyzerConverter: @unchecked Sendable {
    private let lock = Mutex(())
    private let inputFormat: AVAudioFormat
    private let targetFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    init(inputFormat: AVAudioFormat, targetFormat: AVAudioFormat) {
        self.inputFormat = inputFormat
        self.targetFormat = targetFormat
        converter = inputFormat == targetFormat ? nil : AVAudioConverter(from: inputFormat, to: targetFormat)
    }

    func convert(_ buffer: AVAudioPCMBuffer, consume: (AVAudioPCMBuffer) -> Void) {
        guard buffer.frameLength > 0 else { return }
        lock.withLock { _ in
            guard let converter else {
                consume(buffer)
                return
            }
            let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)
            let capacity = max(AVAudioFrameCount(1), AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16)
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
                return
            }
            let supply = OneShotDictationAudioBox(buffer)
            var convertError: NSError?
            let status = converter.convert(to: output, error: &convertError) { _, outStatus in
                guard let next = supply.take() else {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return next
            }
            guard convertError == nil, status != .error, output.frameLength > 0 else {
                return
            }
            consume(output)
        }
    }
}

protocol DictationRecordingLease: Sendable {
    func acquireRecordingLease() throws -> UUID
    func releaseRecordingLease(_ leaseID: UUID)
}

#if os(iOS)
    extension ClientAudioSessionCoordinator: DictationRecordingLease {}
#endif

final class DictationAudioEngineBox: @unchecked Sendable {
    private let coordinator: (any DictationRecordingLease)?
    private let lock = Mutex(())
    private var engine: AVAudioEngine?
    #if os(macOS)
        var microphone: MacAudioInput?
    #endif
    private var hasTap = false
    private var recordingLeaseID: UUID?

    init(coordinator: (any DictationRecordingLease)?, engine: AVAudioEngine? = nil) {
        self.coordinator = coordinator
        self.engine = engine
    }

    func owns(_ object: Any?) -> Bool {
        guard let candidate = object as? AVAudioEngine else { return false }
        return lock.withLock { _ in engine === candidate }
    }

    func start(
        targetFormat: AVAudioFormat,
        inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    ) throws(DictationBackendError) {
        try start(targetFormat: targetFormat) { input in
            inputContinuation.yield(AnalyzerInput(buffer: input))
        }
    }

    func start(
        targetFormat: AVAudioFormat,
        consume: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) throws(DictationBackendError) {
        let leaseID: UUID?
        do {
            leaseID = try coordinator?.acquireRecordingLease()
        } catch {
            throw .audioEngineFailed(error.localizedDescription)
        }
        lock.withLock { _ in recordingLeaseID = leaseID }

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        #if os(macOS)
            let input = microphone
            do {
                try input?.configure(inputNode)
            } catch {
                releaseRecordingSession()
                throw .audioEngineFailed(error.localizedDescription)
            }
        #endif
        let tapFormat = inputNode.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0, tapFormat.channelCount > 0 else {
            releaseRecordingSession()
            throw .audioEngineFailed("Microphone input format is unavailable.")
        }
        let converter = PCMToAnalyzerConverter(inputFormat: tapFormat, targetFormat: targetFormat)
        do {
            try inputNode.installAudioTap(onBus: 0, bufferSize: 2048, format: tapFormat) { buffer, _ in
                let copy = AVAudioPCMBuffer(copying: buffer)
                #if os(macOS)
                    input?.prepareForSpeech(copy)
                #endif
                converter.convert(copy, consume: consume)
            }
        } catch {
            releaseRecordingSession()
            throw .audioEngineFailed(error.localizedDescription)
        }
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            releaseRecordingSession()
            throw .audioEngineFailed(error.localizedDescription)
        }
        lock.withLock { _ in
            engine = newEngine
            hasTap = true
        }
    }

    func stop() {
        let result: (engine: AVAudioEngine?, leaseID: UUID?) = lock.withLock { _ in
            let current = engine
            if hasTap {
                current?.inputNode.removeTap(onBus: 0)
                hasTap = false
            }
            engine = nil
            let currentLease = recordingLeaseID
            recordingLeaseID = nil
            return (current, currentLease)
        }
        result.engine?.stop()
        if let leaseID = result.leaseID {
            coordinator?.releaseRecordingLease(leaseID)
        }
    }

    private func releaseRecordingSession() {
        let currentLease = lock.withLock { _ -> UUID? in
            let current = recordingLeaseID
            recordingLeaseID = nil
            return current
        }
        if let currentLease {
            coordinator?.releaseRecordingLease(currentLease)
        }
    }
}
