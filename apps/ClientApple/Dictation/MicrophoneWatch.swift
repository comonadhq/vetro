import AVFoundation
import Foundation

final class MicrophoneWatch: Sendable {
    private let tokens = NotificationTokenListBox()

    init(_ box: DictationAudioEngineBox, ended: @escaping @Sendable (DictationCancellationReason) -> Void) {
        let center = NotificationCenter.default
        let change = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak box] notice in
            guard box?.owns(notice.object) == true else { return }
            ended(Self.engineChange)
        }
        #if os(macOS)
            tokens.store([change])
        #else
            let interruption = center.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification,
                object: nil,
                queue: nil
            ) { notice in
                let key = AVAudioSession.deactivationContextKey
                let context = notice.userInfo?[key] as? AVAudioSession.DeactivationContext
                guard context?.source == .system else { return }
                ended(.microphoneTaken)
            }
            let reset = center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: nil,
                queue: nil
            ) { _ in
                ended(.audioUnavailable)
            }
            tokens.store([change, interruption, reset])
        #endif
    }

    #if os(macOS)
        private static let engineChange = DictationCancellationReason.audioUnavailable
    #else
        private static let engineChange = DictationCancellationReason.microphoneChanged
    #endif

    func stop() {
        tokens.clear()
    }
}
