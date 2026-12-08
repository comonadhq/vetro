import AVFoundation
import Foundation
import Synchronization

enum ClientAudioSessionMode: Equatable, Sendable {
    case inactive
    case playback
    case playAndRecord
}

protocol ClientAudioSessionModeApplying: Sendable {
    func apply(_ mode: ClientAudioSessionMode) throws
}

struct SystemClientAudioSessionModeApplier: ClientAudioSessionModeApplying {
    func apply(_ mode: ClientAudioSessionMode) throws {
        let session = AVAudioSession.sharedInstance()
        switch mode {
        case .inactive:
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        case .playback:
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        case .playAndRecord:
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
            )
            try session.setActive(true)
        }
    }
}

final class ClientAudioSessionCoordinator: Sendable {
    private struct State {
        var playbackActive = false
        var activeRecordingLeases: Set<UUID> = []
        var appliedMode: ClientAudioSessionMode = .inactive

        var desiredMode: ClientAudioSessionMode {
            if !activeRecordingLeases.isEmpty {
                return .playAndRecord
            }
            return playbackActive ? .playback : .inactive
        }
    }

    private struct ActivationPlan {
        let wasActive: Bool
        let currentMode: ClientAudioSessionMode
        let nextMode: ClientAudioSessionMode
    }

    static let shared = ClientAudioSessionCoordinator()

    private let applier: any ClientAudioSessionModeApplying
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.client.audiosession.coordinator")
    private let state = Mutex(State())

    init(applier: any ClientAudioSessionModeApplying = SystemClientAudioSessionModeApplier()) {
        self.applier = applier
    }

    var currentMode: ClientAudioSessionMode {
        state.withLock { $0.appliedMode }
    }

    func activatePlayback() throws {
        try queue.sync {
            let plan = state.withLock { current -> ActivationPlan in
                let wasActive = current.playbackActive
                current.playbackActive = true
                return ActivationPlan(
                    wasActive: wasActive,
                    currentMode: current.appliedMode,
                    nextMode: current.desiredMode
                )
            }
            guard plan.currentMode != plan.nextMode else {
                return
            }
            do {
                try applier.apply(plan.nextMode)
                state.withLock { $0.appliedMode = plan.nextMode }
            } catch {
                state.withLock { $0.playbackActive = plan.wasActive }
                throw error
            }
        }
    }

    func deactivatePlayback() {
        queue.sync {
            let transition = state.withLock { current -> (ClientAudioSessionMode, ClientAudioSessionMode) in
                current.playbackActive = false
                return (current.appliedMode, current.desiredMode)
            }
            guard transition.0 != transition.1 else {
                return
            }
            if (try? applier.apply(transition.1)) != nil {
                state.withLock { $0.appliedMode = transition.1 }
            }
        }
    }

    func acquireRecordingLease() throws -> UUID {
        try queue.sync {
            let leaseID = UUID()
            let transition = state.withLock { current -> (ClientAudioSessionMode, ClientAudioSessionMode) in
                current.activeRecordingLeases.insert(leaseID)
                return (current.appliedMode, current.desiredMode)
            }
            guard transition.0 != transition.1 else {
                return leaseID
            }
            do {
                try applier.apply(transition.1)
                state.withLock { $0.appliedMode = transition.1 }
                return leaseID
            } catch {
                state.withLock { _ = $0.activeRecordingLeases.remove(leaseID) }
                throw error
            }
        }
    }

    func releaseRecordingLease(_ leaseID: UUID) {
        queue.sync {
            let transition = state.withLock { current -> (ClientAudioSessionMode, ClientAudioSessionMode)? in
                guard current.activeRecordingLeases.remove(leaseID) != nil else {
                    return nil
                }
                return (current.appliedMode, current.desiredMode)
            }
            guard let transition, transition.0 != transition.1 else {
                return
            }
            if (try? applier.apply(transition.1)) != nil {
                state.withLock { $0.appliedMode = transition.1 }
            }
        }
    }
}
