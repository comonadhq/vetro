import Foundation

enum SessionEndAction: String, CaseIterable, Identifiable, Sendable {
    case nothing
    case lock
    case sleep

    var id: Self {
        self
    }
}

struct EndedSession: Equatable, Sendable {
    let sessionID: UUID
    let deviceName: String
    let peerKeyFingerprint: String
}

enum SessionEndMoment: Equatable, Sendable {
    case waitIsOver
    case waitWithASleepIsOver
    case macWillSleep
}

enum SessionEndResult: Equatable, Sendable {
    case done
    case sleepsLater
    case alreadyLocked
    case macInUse
    case otherUser
    case stopped
    case lockFailed
    case sleepFailed

    var changedTheMac: Bool {
        switch self {
        case .done, .sleepsLater, .sleepFailed: true
        case .alreadyLocked, .macInUse, .otherUser, .stopped, .lockFailed: false
        }
    }

    var label: String {
        switch self {
        case .done: "done"
        case .sleepsLater: "locked_sleep_later"
        case .alreadyLocked: "already_locked"
        case .macInUse: "skipped_mac_in_use"
        case .otherUser: "skipped_other_user"
        case .stopped: "stopped"
        case .lockFailed: "lock_failed"
        case .sleepFailed: "locked_sleep_failed"
        }
    }
}

enum SessionEndRule {
    static let quietTime = Duration.seconds(30)

    static func reasonToSkip(
        _ action: SessionEndAction,
        state: HostUnlockSessionState,
        quietFor: Duration
    ) -> SessionEndResult? {
        guard state.isOnConsole, state.isLoginDone else {
            return .otherUser
        }
        if state.isScreenLocked, action == .lock {
            return .alreadyLocked
        }
        return quietFor < quietTime ? .macInUse : nil
    }
}

enum SystemSleep {
    static var total: Duration {
        let awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let all = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        return .nanoseconds(Int64(clamping: all - awake))
    }
}
