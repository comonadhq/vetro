import Foundation

public enum TransportProfile: Equatable, Sendable {
    case localNetwork
    case tailscaleDirect
    case cloudflareTunnel

    public var minBitrateBps: Int {
        switch self {
        case .localNetwork:
            2_000_000
        case .tailscaleDirect:
            1_000_000
        case .cloudflareTunnel:
            500_000
        }
    }

    public var initialBitrateBps: Int {
        switch self {
        case .localNetwork:
            12_000_000
        case .tailscaleDirect:
            6_000_000
        case .cloudflareTunnel:
            3_000_000
        }
    }

    public var maxBitrateBps: Int {
        switch self {
        case .localNetwork:
            20_000_000
        case .tailscaleDirect:
            12_000_000
        case .cloudflareTunnel:
            6_000_000
        }
    }

    public var maxFPS: Int {
        switch self {
        case .localNetwork, .tailscaleDirect:
            60
        case .cloudflareTunnel:
            45
        }
    }

    public var maxPendingMediaFrames: Int {
        switch self {
        case .localNetwork, .tailscaleDirect:
            2
        case .cloudflareTunnel:
            1
        }
    }

    public var highRttThresholdMs: Double {
        switch self {
        case .localNetwork:
            40
        case .tailscaleDirect:
            120
        case .cloudflareTunnel:
            180
        }
    }
}

public struct CongestionSnapshot: Equatable, Sendable {
    public let rttMs: Double
    public let pendingMediaFrames: Int
    public let packetLossRatio: Double
    public let hasUnrecoveredGap: Bool

    public init(
        rttMs: Double,
        pendingMediaFrames: Int,
        packetLossRatio: Double,
        hasUnrecoveredGap: Bool = false
    ) {
        self.rttMs = max(0, rttMs.isFinite ? rttMs : 0)
        self.pendingMediaFrames = max(0, pendingMediaFrames)
        let finiteLoss = packetLossRatio.isFinite ? packetLossRatio : 1
        self.packetLossRatio = min(1, max(0, finiteLoss))
        self.hasUnrecoveredGap = hasUnrecoveredGap
    }

    public init(
        rttMs: Double?,
        pendingMediaFrames: Int,
        packetLossRatio: Double?,
        hasUnrecoveredGap: Bool = false
    ) {
        self.init(
            rttMs: rttMs ?? 0,
            pendingMediaFrames: pendingMediaFrames,
            packetLossRatio: packetLossRatio ?? 0,
            hasUnrecoveredGap: hasUnrecoveredGap
        )
    }

    public static func windowDropRatio(droppedDelta: UInt64, sentDelta: UInt64) -> Double {
        let total = droppedDelta.addingReportingOverflow(sentDelta)
        let denominator = total.overflow ? UInt64.max : total.partialValue
        guard denominator > 0 else {
            return 0
        }
        return min(1, max(0, Double(droppedDelta) / Double(denominator)))
    }
}

public enum FrameSendAction: Equatable, Sendable {
    case send
    case dropDeltaAndWaitForKeyframe
    case forceKeyframe
}

public struct BitrateDecision: Equatable, Sendable {
    public let targetBitrateBps: Int
    public let targetFPS: Int
    public let frameAction: FrameSendAction

    public init(targetBitrateBps: Int, targetFPS: Int, frameAction: FrameSendAction) {
        self.targetBitrateBps = targetBitrateBps
        self.targetFPS = targetFPS
        self.frameAction = frameAction
    }
}

public struct AdaptiveRateController: Equatable, Sendable {
    public static let minFPS = 15

    public let profile: TransportProfile
    public private(set) var currentBitrateBps: Int
    public private(set) var currentFPS: Int
    private var awaitingKeyframeRecovery = false
    private var consecutiveHealthySamples = 0

    public init(profile: TransportProfile) {
        self.profile = profile
        currentBitrateBps = profile.initialBitrateBps
        currentFPS = profile.maxFPS
    }

    public mutating func evaluate(_ snapshot: CongestionSnapshot) -> BitrateDecision {
        if snapshot.hasUnrecoveredGap {
            awaitingKeyframeRecovery = true
        }
        if snapshot.pendingMediaFrames >= profile.maxPendingMediaFrames {
            consecutiveHealthySamples = 0
            awaitingKeyframeRecovery = true
            currentBitrateBps = clampBitrate(Int(Double(currentBitrateBps) * 0.7))
            currentFPS = clampFPS(currentFPS - 10)
            return BitrateDecision(
                targetBitrateBps: currentBitrateBps,
                targetFPS: currentFPS,
                frameAction: .dropDeltaAndWaitForKeyframe
            )
        }

        if snapshot.packetLossRatio >= 0.02 || snapshot.rttMs > profile.highRttThresholdMs {
            consecutiveHealthySamples = 0
            currentBitrateBps = clampBitrate(Int(Double(currentBitrateBps) * 0.8))
            currentFPS = clampFPS(currentFPS - 5)
            let action = resolveRecoveryAction(pendingMediaFrames: snapshot.pendingMediaFrames)
            return BitrateDecision(targetBitrateBps: currentBitrateBps, targetFPS: currentFPS, frameAction: action)
        }

        consecutiveHealthySamples += 1
        let stepBps = max(250_000, profile.maxBitrateBps / 20)
        currentBitrateBps = clampBitrate(currentBitrateBps + stepBps)
        if consecutiveHealthySamples >= 3 {
            currentFPS = clampFPS(currentFPS + 5)
        }
        let action = resolveRecoveryAction(pendingMediaFrames: snapshot.pendingMediaFrames)
        return BitrateDecision(targetBitrateBps: currentBitrateBps, targetFPS: currentFPS, frameAction: action)
    }

    private mutating func resolveRecoveryAction(pendingMediaFrames: Int) -> FrameSendAction {
        if awaitingKeyframeRecovery, pendingMediaFrames == 0 {
            awaitingKeyframeRecovery = false
            return .forceKeyframe
        }
        return .send
    }

    private func clampBitrate(_ value: Int) -> Int {
        min(profile.maxBitrateBps, max(profile.minBitrateBps, value))
    }

    private func clampFPS(_ value: Int) -> Int {
        min(profile.maxFPS, max(Self.minFPS, value))
    }
}
