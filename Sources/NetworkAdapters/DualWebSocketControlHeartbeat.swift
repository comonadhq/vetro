import CoreProtocol
import Foundation

public struct ControlHeartbeatPolicy: Equatable, Sendable {
    public let interval: Duration
    public let timeout: Duration

    public static let `default` = Self(interval: .milliseconds(750), timeout: .milliseconds(1500))
    public static let disabled = Self(interval: .zero, timeout: .zero)

    public var isEnabled: Bool {
        interval > .zero && timeout > .zero
    }

    public init(interval: Duration, timeout: Duration) {
        self.interval = interval > .zero ? interval : .zero
        self.timeout = timeout > .zero ? timeout : .zero
    }
}

public enum ControlHeartbeatAction: Equatable, Sendable {
    case none
    case sendPing(timestampMs: UInt64)
    case sendPong(timestampMs: UInt64)
    case measuredRTT(Duration)
    case expired
}

public struct ControlHeartbeat: Sendable {
    public static let correlationBit: UInt64 = 1 << 63

    public let policy: ControlHeartbeatPolicy
    public private(set) var latestRTT: Duration?

    private var nextSequence: UInt64 = 1
    private var outstandingTag: UInt64?
    private var outstandingSentAt: ContinuousClock.Instant?
    private var lastActivityAt: ContinuousClock.Instant

    public init(policy: ControlHeartbeatPolicy, now: ContinuousClock.Instant = .now) {
        self.policy = policy
        lastActivityAt = now
    }

    public static func isHeartbeatTag(_ timestampMs: UInt64) -> Bool {
        (timestampMs & correlationBit) != 0
    }

    public var tickCadence: Duration {
        guard policy.isEnabled else {
            return .seconds(1)
        }
        let halfInterval = policy.interval / 2
        let quarterTimeout = policy.timeout / 4
        let candidate = min(halfInterval, quarterTimeout)
        return max(.milliseconds(10), min(.milliseconds(50), candidate))
    }

    public mutating func tick(at now: ContinuousClock.Instant) -> ControlHeartbeatAction {
        guard policy.isEnabled else {
            return .none
        }
        if let sentAt = outstandingSentAt {
            if now - sentAt >= policy.timeout {
                return .expired
            }
            return .none
        }
        guard now - lastActivityAt >= policy.interval else {
            return .none
        }
        let tag = Self.correlationBit | nextSequence
        nextSequence &+= 1
        if nextSequence == 0 {
            nextSequence = 1
        }
        outstandingTag = tag
        outstandingSentAt = now
        return .sendPing(timestampMs: tag)
    }

    public mutating func receive(_ message: ControlMessage, at now: ContinuousClock.Instant) -> ControlHeartbeatAction {
        switch message {
        case let .ping(timestampMs) where Self.isHeartbeatTag(timestampMs):
            return .sendPong(timestampMs: timestampMs)
        case let .pong(timestampMs) where Self.isHeartbeatTag(timestampMs):
            guard let expected = outstandingTag, expected == timestampMs, let sentAt = outstandingSentAt else {
                return .none
            }
            outstandingTag = nil
            outstandingSentAt = nil
            let rtt = max(.zero, now - sentAt)
            latestRTT = rtt
            lastActivityAt = now
            return .measuredRTT(rtt)
        case .hello, .welcome, .selectDisplay, .focusWindow, .requestKeyframe,
             .setInputEnabled, .ping, .pong, .clipboardFromHost, .revokeSession,
             .configureVirtualDisplay, .displaysUpdated, .listWindows,
             .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            return .none
        }
    }
}
