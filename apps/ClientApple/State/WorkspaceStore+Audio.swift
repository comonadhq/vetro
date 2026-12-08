import CoreProtocol
import Foundation

struct ClientProductivityConfiguration: @unchecked Sendable {
    let audioLeaseInterval: Duration
    let audioClock: any Clock<Duration>
    let fileDropCreditTimeout: Duration
    let fileDropClock: any Clock<Duration>
    let audioDefaults: UserDefaults?

    init(
        audioLeaseInterval: Duration = .milliseconds(1500),
        audioClock: any Clock<Duration> = ContinuousClock(),
        fileDropCreditTimeout: Duration = .seconds(15),
        fileDropClock: any Clock<Duration> = ContinuousClock(),
        audioDefaults: UserDefaults? = nil
    ) {
        self.audioLeaseInterval = audioLeaseInterval
        self.audioClock = audioClock
        self.fileDropCreditTimeout = fileDropCreditTimeout
        self.fileDropClock = fileDropClock
        self.audioDefaults = audioDefaults
    }
}

struct ClientProductivityState {
    var isAudioEnabled = false
    var hostAudioState: AudioStreamState = .silent(.notRequested)
    var audioToggleEpoch: UInt64 = 0
    var audioLeaseEpoch: UInt64 = 0
    var audioLeaseTask: Task<Void, Never>?
    var fileTransferProgress: ClientFileTransferProgress = .idle
}

private func sleepClientAudioLease<C: Clock>(on clock: C, duration: Duration) async throws
    where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension WorkspaceStore {
    var isAudioEnabled: Bool {
        productivity.isAudioEnabled
    }

    var hostAudioState: AudioStreamState {
        productivity.hostAudioState
    }

    var fileTransferProgress: ClientFileTransferProgress {
        productivity.fileTransferProgress
    }

    var currentAudioPolicy: ClientAudioPolicy {
        ClientAudioPolicy(
            isAudioEnabled: productivity.isAudioEnabled,
            isSceneActive: isSceneActive,
            isPrivacyLocked: faceIDLockController.shouldBlockVideoFrames,
            isConnected: connectionState.isConnected
        )
    }

    func setAudioEnabled(_ enabled: Bool) async {
        productivity.audioToggleEpoch &+= 1
        let toggleEpoch = productivity.audioToggleEpoch
        let sessionToken = activeSessionToken
        productivity.isAudioEnabled = enabled
        productivityConfig.audioDefaults?.set(enabled, forKey: ClientAudioPreference.storageKey)
        let policy = currentAudioPolicy
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        if !policy.shouldPlayAudio {
            stopAudioLeaseRenewal()
            await activeTransport?.flushInboundAudio()
        }
        guard productivity.audioToggleEpoch == toggleEpoch,
              activeSessionToken == sessionToken,
              connectionState.isConnected
        else {
            return
        }
        let latestPolicy = currentAudioPolicy
        if latestPolicy.shouldPlayAudio {
            await sendControlMessage(.clientActivity(.foreground))
            guard productivity.audioToggleEpoch == toggleEpoch,
                  activeSessionToken == sessionToken,
                  connectionState.isConnected,
                  currentAudioPolicy.shouldPlayAudio
            else {
                return
            }
            await sendControlMessage(.setAudioEnabled(true))
            if productivity.audioToggleEpoch == toggleEpoch, activeSessionToken == sessionToken {
                startAudioLeaseRenewalIfNeeded()
            }
        } else {
            await sendControlMessage(.setAudioEnabled(enabled))
        }
    }

    func handleIncomingAudioPacket(_ packet: AudioFramePacket) {
        guard currentAudioPolicy.shouldPlayAudio else {
            audioController.setPlaybackAllowed(false)
            audioController.receive(packet)
            return
        }
        audioController.receive(packet)
    }

    func handleIncomingAudioState(_ state: AudioStreamState) {
        productivity.hostAudioState = state
        if case .silent = state {
            audioController.setPlaybackAllowed(false)
            audioController.setPlaybackAllowed(currentAudioPolicy.shouldPlayAudio)
        }
    }

    func syncAudioLifecycleSynchronously() -> Task<Void, Never>? {
        let policy = currentAudioPolicy
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        if !policy.shouldPlayAudio {
            stopAudioLeaseRenewal()
        }
        guard connectionState.isConnected else {
            return nil
        }
        let activity = policy.effectiveActivity
        let shouldRenew = policy.shouldPlayAudio
        let token = activeSessionToken
        let transport = activeTransport
        return Task { @MainActor [weak self] in
            if !shouldRenew {
                await transport?.flushInboundAudio()
            }
            guard let self, self.activeSessionToken == token, self.connectionState.isConnected else {
                return
            }
            await self.sendControlMessage(.clientActivity(activity))
            if shouldRenew {
                self.startAudioLeaseRenewalIfNeeded()
            }
        }
    }

    func sendInitialProductivityStateOnWelcome() async {
        let policy = currentAudioPolicy
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        await sendControlMessage(.clientActivity(policy.effectiveActivity))
        if productivity.isAudioEnabled {
            await sendControlMessage(.setAudioEnabled(true))
        }
        if policy.shouldPlayAudio {
            startAudioLeaseRenewalIfNeeded()
        }
    }

    func stopClientProductivityForSessionEnd() async {
        stopAudioLeaseRenewal()
        audioController.resetForSessionEnd()
        productivity.hostAudioState = .silent(.notRequested)
        await fileDropSender.cancel(failure: .disconnected, sendBulk: nil)
        if case let .verifying(_, fileName) = productivity.fileTransferProgress {
            productivity.fileTransferProgress = .unconfirmed(fileName: fileName)
        } else if productivity.fileTransferProgress.isActive {
            productivity.fileTransferProgress = .idle
        }
    }

    func startAudioLeaseRenewalIfNeeded() {
        guard currentAudioPolicy.shouldPlayAudio else {
            stopAudioLeaseRenewal()
            return
        }
        stopAudioLeaseRenewal()
        productivity.audioLeaseEpoch &+= 1
        let expectedEpoch = productivity.audioLeaseEpoch
        let token = activeSessionToken
        let interval = productivityConfig.audioLeaseInterval
        let leaseClock = productivityConfig.audioClock
        productivity.audioLeaseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleepClientAudioLease(on: leaseClock, duration: interval)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.productivity.audioLeaseEpoch == expectedEpoch,
                      self.activeSessionToken == token,
                      self.currentAudioPolicy.shouldPlayAudio
                else {
                    return
                }
                await self.sendControlMessage(.clientActivity(.foreground))
            }
        }
    }

    func stopAudioLeaseRenewal() {
        productivity.audioLeaseEpoch &+= 1
        productivity.audioLeaseTask?.cancel()
        productivity.audioLeaseTask = nil
    }
}
