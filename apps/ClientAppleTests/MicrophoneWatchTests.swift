import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import VetroClient

@Suite("The change of a microphone")
struct MicrophoneWatchTests {
    @Test("Only a change of the own audio engine ends the microphone [control:voice-engine-watch]")
    func onlyTheOwnEngineCounts() {
        let engine = AVAudioEngine()
        let box = DictationAudioEngineBox(coordinator: nil, engine: engine)
        let ends = Mutex<[DictationCancellationReason]>([])
        let watch = MicrophoneWatch(box) { reason in ends.withLock { $0.append(reason) } }
        let center = NotificationCenter.default
        center.post(name: .AVAudioEngineConfigurationChange, object: AVAudioEngine())
        #expect(ends.withLock(\.self).isEmpty)
        center.post(name: .AVAudioEngineConfigurationChange, object: engine)
        #expect(ends.withLock(\.self) == [.microphoneChanged])
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        #expect(ends.withLock(\.self) == [.microphoneChanged, .audioUnavailable])
        watch.stop()
        center.post(name: .AVAudioEngineConfigurationChange, object: engine)
        #expect(ends.withLock(\.self).count == 2)
    }
}
