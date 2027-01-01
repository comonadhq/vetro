import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct FailoverConfiguration: Sendable {
    typealias Sleeper = @Sendable (Duration) async throws -> Void

    let maxCycles: Int
    let hostUpdateMaxCycles: Int
    let baseBackoffSeconds: TimeInterval
    let maxBackoffSeconds: TimeInterval
    let staggerDelay: Duration
    let probeTimeoutSeconds: TimeInterval
    let connectTimeoutSeconds: TimeInterval
    let welcomeTimeoutSeconds: TimeInterval
    let sleeper: Sleeper

    init(
        maxCycles: Int = 5,
        hostUpdateMaxCycles: Int? = nil,
        baseBackoffSeconds: TimeInterval = 1.0,
        maxBackoffSeconds: TimeInterval = 30.0,
        staggerDelay: Duration = .milliseconds(150),
        probeTimeoutSeconds: TimeInterval = 3.0,
        connectTimeoutSeconds: TimeInterval = 5.0,
        welcomeTimeoutSeconds: TimeInterval = 5.0,
        sleeper: @escaping Sleeper = { try await Task.sleep(for: $0) }
    ) {
        let clampedCycles = max(1, maxCycles)
        self.maxCycles = clampedCycles
        self.hostUpdateMaxCycles = max(clampedCycles, hostUpdateMaxCycles ?? (clampedCycles >= 5 ? 10 : clampedCycles))
        self.baseBackoffSeconds = max(0, baseBackoffSeconds)
        self.maxBackoffSeconds = max(baseBackoffSeconds, maxBackoffSeconds)
        self.staggerDelay = staggerDelay
        self.probeTimeoutSeconds = max(0.05, probeTimeoutSeconds)
        self.connectTimeoutSeconds = max(0.05, connectTimeoutSeconds)
        self.welcomeTimeoutSeconds = max(0.05, welcomeTimeoutSeconds)
        self.sleeper = sleeper
    }

    static let `default` = Self()
}

enum FailoverStatus: Equatable, Sendable {
    case idle
    case reconnecting(hostName: String, activeRoute: TransportRoute?, cycle: Int, maxCycles: Int)
    case reconnectingAfterHostUpdate(hostName: String, targetVersion: String?, cycle: Int, maxCycles: Int)
    case waitingForNetwork(hostName: String)
    case exhausted

    static let stillLooking: LocalizedStringResource = "Still looking. Your windows on the Mac stay open."

    var tries: (cycle: Int, maxCycles: Int)? {
        switch self {
        case let .reconnecting(_, _, cycle, maxCycles), let .reconnectingAfterHostUpdate(_, _, cycle, maxCycles):
            (cycle, maxCycles)
        case .idle, .waitingForNetwork, .exhausted:
            nil
        }
    }

    var isReconnecting: Bool {
        switch self {
        case .reconnecting, .reconnectingAfterHostUpdate:
            true
        case .idle, .waitingForNetwork, .exhausted:
            false
        }
    }

    var isWaitingForNetwork: Bool {
        if case .waitingForNetwork = self { true } else { false }
    }

    var isVisible: Bool {
        self != .idle && self != .exhausted
    }

    var titleText: LocalizedStringResource {
        switch self {
        case .idle, .exhausted:
            ""
        case let .reconnecting(hostName, activeRoute, _, _):
            if let routeLabel = activeRoute?.localizedDisplayName {
                "Reconnecting to \(hostName) via \(routeLabel)"
            } else {
                "Reconnecting to \(hostName)"
            }
        case let .reconnectingAfterHostUpdate(hostName, targetVersion, _, _):
            if let targetVersion {
                "Updating \(hostName) to \(targetVersion)"
            } else {
                "Updating \(hostName)"
            }
        case .waitingForNetwork:
            "This device has no network."
        }
    }

    var detailText: LocalizedStringResource {
        switch self {
        case .idle, .exhausted:
            ""
        case .reconnecting:
            Self.stillLooking
        case .reconnectingAfterHostUpdate:
            "Vetro restarts on the Mac. This can take a minute."
        case let .waitingForNetwork(hostName):
            "Vetro connects to \(hostName) again when the network returns."
        }
    }
}

struct FailoverWelcomePayload: Equatable, Sendable {
    let hostName: String
    let displays: [DisplayDescriptor]
    let inputEnabled: Bool
    let features: ProtocolFeatureSet

    init(
        hostName: String,
        displays: [DisplayDescriptor],
        inputEnabled: Bool,
        features: ProtocolFeatureSet = .v1Baseline
    ) {
        self.hostName = hostName
        self.displays = displays
        self.inputEnabled = inputEnabled
        self.features = features
    }
}

struct EstablishedFailoverSession: Sendable {
    let transport: any ClientTransportSession
    let sas: String
    let route: TransportRoute
    let welcome: FailoverWelcomePayload
    let framesBeforeWelcome: [WireFrame]
}

enum FailoverCycleOutcome: Sendable {
    case connected(EstablishedFailoverSession)
    case noEligibleRoutes
    case hostWideRejected(NetworkAdapterError)
    case incompatibleProtocolVersion(UInt16)
    case revoked(RevokeSessionReason)
    case cancelled
    case failed((any Error)?)
}

struct FailoverCycleContext: Sendable {
    let identityKey: NoisePrivateKey
    let record: PairedHostRecord
    let hostKey: NoisePublicKey
    let discoveredHosts: [DiscoveredLocalHost]
    let config: FailoverConfiguration
    var hasTailscaleSignIn = true
    let isValid: @Sendable () async -> Bool
    let onAttemptingRoute: @Sendable (TransportRoute) async -> Void

    var probe: ProbeContext {
        ProbeContext(identityKey: identityKey, hostKey: hostKey, isValid: isValid)
    }
}

struct ProbeContext: Sendable {
    let identityKey: NoisePrivateKey
    let hostKey: NoisePublicKey
    let isValid: @Sendable () async -> Bool
}
