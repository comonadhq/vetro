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
    case waitingForNetwork(hostName: String, detail: LocalizedStringResource)
    case exhausted(hostName: String, detail: LocalizedStringResource)

    var isReconnecting: Bool {
        switch self {
        case .reconnecting, .reconnectingAfterHostUpdate:
            true
        case .idle, .waitingForNetwork, .exhausted:
            false
        }
    }

    var isVisibleBanner: Bool {
        self != .idle
    }

    var titleText: LocalizedStringResource {
        switch self {
        case .idle:
            ""
        case let .reconnecting(hostName, activeRoute, _, _):
            if let routeLabel = activeRoute.map(Self.routeBadge) {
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
        case let .waitingForNetwork(hostName, _):
            "Waiting for network to reach \(hostName)"
        case let .exhausted(hostName, _):
            "Could not reconnect to \(hostName)"
        }
    }

    var detailText: LocalizedStringResource {
        switch self {
        case .idle:
            ""
        case let .reconnecting(_, _, cycle, maxCycles):
            "Attempt \(cycle) of \(maxCycles)"
        case let .reconnectingAfterHostUpdate(_, _, cycle, maxCycles):
            "Waiting for Mac to restart (attempt \(cycle) of \(maxCycles))"
        case let .waitingForNetwork(_, detail), let .exhausted(_, detail):
            detail
        }
    }

    static func routeBadge(for route: TransportRoute) -> LocalizedStringResource {
        route.localizedShortBadge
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

extension RevokeSessionReason {
    var clientMessage: LocalizedStringResource {
        switch self {
        case .peerRevoked:
            "This Mac revoked access for this device. Pair again to reconnect."
        case .hostSleeping:
            "This Mac went to sleep."
        case .hostStopped:
            "This Mac stopped hosting."
        case .sessionPreempted:
            "Another Session replaced this connection."
        case .policyDenied:
            "Access was denied by this Mac's policy."
        case .hostUpdating:
            "Vetro for Mac is restarting to finish an update."
        }
    }
}

enum FailoverCycleOutcome: Sendable {
    case connected(EstablishedFailoverSession)
    case noEligibleRoutes(routeDenial: RouteDenial?)
    case hostWideRejected(NetworkAdapterError)
    case incompatibleProtocolVersion(UInt16)
    case revoked(RevokeSessionReason)
    case cancelled
    case failed(String?, routeDenial: RouteDenial?)
}

struct FailoverCycleContext: Sendable {
    let identityKey: NoisePrivateKey
    let record: PairedHostRecord
    let hostKey: NoisePublicKey
    let discoveredHosts: [DiscoveredLocalHost]
    let config: FailoverConfiguration
    let isValid: @Sendable () async -> Bool
    let hostAllowance: @Sendable () async -> HostAllowance
    let onAttemptingRoute: @Sendable (TransportRoute) async -> Void

    func access(_ route: TransportRoute) async -> RouteAccess {
        await routeAccess(route, for: hostAllowance())
    }
}
