import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public enum WakeOnLANEntitlementStatus: Equatable, Sendable {
    case granted
    case missing
}

public struct WakeOnLANRequest: Sendable {
    public let macAddresses: [MACAddress]
    public let lanRoutes: [TransportRoute]
    public let hostPublicKey: NoisePublicKey
    public let hasLocalNetwork: @Sendable () async -> Bool
    public let entitlementStatus: WakeOnLANEntitlementStatus
    public let timeoutSeconds: TimeInterval
    public let burstCount: Int
    public let probeIntervalSeconds: TimeInterval
    public let canProceed: @Sendable () async -> Bool

    public init(
        macAddresses: [MACAddress],
        lanRoutes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        hasLocalNetwork: @escaping @Sendable () async -> Bool,
        entitlementStatus: WakeOnLANEntitlementStatus,
        timeoutSeconds: TimeInterval = 20.0,
        burstCount: Int = 3,
        probeIntervalSeconds: TimeInterval = 0.75,
        canProceed: @escaping @Sendable () async -> Bool = { true }
    ) {
        self.macAddresses = HostWakeInfo.firstUniqueAddresses(in: macAddresses)
        self.lanRoutes = lanRoutes
        self.hostPublicKey = hostPublicKey
        self.hasLocalNetwork = hasLocalNetwork
        self.entitlementStatus = entitlementStatus
        self.timeoutSeconds = max(0.05, timeoutSeconds)
        self.burstCount = min(3, max(1, burstCount))
        self.probeIntervalSeconds = max(0.01, probeIntervalSeconds)
        self.canProceed = canProceed
    }
}

public struct WakeOnLANReady: Equatable, Sendable {
    public let route: TransportRoute
    public let broadcastsSent: Int
    public let probeAttempts: Int

    public init(route: TransportRoute, broadcastsSent: Int, probeAttempts: Int) {
        self.route = route
        self.broadcastsSent = broadcastsSent
        self.probeAttempts = probeAttempts
    }
}

public enum WakeOnLANError: Error, Equatable, Sendable {
    case cancelled
    case missingEntitlement
    case localNetworkPermissionDenied
    case missingMACAddress
    case notOnLocalNetwork
    case authFailed
    case protocolVersionMismatch(UInt16)
    case timedOut
    case broadcastFailed(String)
}

public struct WakeOnLANClient: Sendable {
    public typealias BroadcastTargetProvider = @Sendable () -> [WakeOnLANInterfaceTarget]
    public typealias BroadcastSender = @Sendable (
        Data,
        [WakeOnLANInterfaceTarget],
        UInt16
    ) throws(WakeOnLANBroadcastError) -> Void
    public typealias HostReadinessProber = @Sendable (
        String,
        UInt16,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Void
    public typealias SleepFunction = @Sendable (Duration) async throws -> Void

    private let broadcastTargets: BroadcastTargetProvider
    private let sendBroadcast: BroadcastSender
    private let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    private let probeHost: HostReadinessProber
    private let sleep: SleepFunction
    private let maxProbeAttempts: Int

    public init(
        clientStaticKey: NoisePrivateKey,
        broadcastTargets: @escaping BroadcastTargetProvider = { WakeOnLANBroadcastTargets.liveBoundTargets() },
        sendBroadcast: @escaping BroadcastSender = { packet, targets, port throws(WakeOnLANBroadcastError) in
            try UDPWakeOnLANBroadcaster.send(packet: packet, to: targets, port: port)
        },
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        sleep: @escaping SleepFunction = { try await Task.sleep(for: $0) },
        maxProbeAttempts: Int = 32
    ) {
        self.broadcastTargets = broadcastTargets
        self.sendBroadcast = sendBroadcast
        self.hostAddressResolver = hostAddressResolver
        self.sleep = sleep
        self.maxProbeAttempts = max(1, maxProbeAttempts)
        probeHost = { host, port, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: clientStaticKey)
            _ = try await transport.probe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    public init(
        broadcastTargets: @escaping BroadcastTargetProvider,
        sendBroadcast: @escaping BroadcastSender,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        probeHost: @escaping HostReadinessProber,
        sleep: @escaping SleepFunction = { try await Task.sleep(for: $0) },
        maxProbeAttempts: Int = 32
    ) {
        self.broadcastTargets = broadcastTargets
        self.sendBroadcast = sendBroadcast
        self.hostAddressResolver = hostAddressResolver
        self.probeHost = probeHost
        self.sleep = sleep
        self.maxProbeAttempts = max(1, maxProbeAttempts)
    }

    public func wakeHost(_ request: WakeOnLANRequest) async -> Result<WakeOnLANReady, WakeOnLANError> {
        let targets: [WakeTarget]
        switch await validatePreflight(request) {
        case let .success(readyTargets):
            targets = readyTargets
        case let .failure(error):
            return .failure(error)
        }

        let deadline = ContinuousClock.now + .seconds(request.timeoutSeconds)
        var broadcastsSent = 0

        for attempt in 1 ... maxProbeAttempts {
            if let stopError = await checkLoopGuards(deadline: deadline, canProceed: request.canProceed) {
                return .failure(stopError)
            }
            if attempt <= request.burstCount {
                switch await sendMagicPacketBurst(
                    macAddresses: request.macAddresses,
                    hasLocalNetwork: request.hasLocalNetwork,
                    canProceed: request.canProceed
                ) {
                case let .success(sent):
                    broadcastsSent += sent
                case let .failure(error):
                    return .failure(error)
                }
            }
            switch await runProbeStep(targets, deadline: deadline, canProceed: request.canProceed) {
            case let .ready(route):
                return .success(
                    WakeOnLANReady(route: route, broadcastsSent: broadcastsSent, probeAttempts: attempt)
                )
            case let .terminal(error):
                return .failure(error)
            case .notYetReady:
                break
            }
            if let waitError = await waitForNextProbe(
                attempt: attempt,
                intervalSeconds: request.probeIntervalSeconds,
                deadline: deadline
            ) {
                return .failure(waitError)
            }
        }
        return .failure(.timedOut)
    }
}

private extension WakeOnLANClient {
    struct WakeTarget {
        let route: TransportRoute
        let host: String
        let port: UInt16
        let hostPublicKey: NoisePublicKey
    }

    enum ProbeAttemptOutcome {
        case ready(TransportRoute)
        case notYetReady
        case terminal(WakeOnLANError)
    }

    func validatePreflight(_ request: WakeOnLANRequest) async -> Result<[WakeTarget], WakeOnLANError> {
        guard !Task.isCancelled, await request.canProceed() else {
            return .failure(.cancelled)
        }
        guard request.entitlementStatus == .granted else {
            return .failure(.missingEntitlement)
        }
        guard !request.macAddresses.isEmpty else {
            return .failure(.missingMACAddress)
        }
        let targets = request.lanRoutes.compactMap { route -> WakeTarget? in
            guard case let .localNetwork(host, port) = route else {
                return nil
            }
            return WakeTarget(route: route, host: host, port: port, hostPublicKey: request.hostPublicKey)
        }
        guard await request.hasLocalNetwork(), !targets.isEmpty, !broadcastTargets().isEmpty else {
            return .failure(.notOnLocalNetwork)
        }
        return .success(targets)
    }

    func checkLoopGuards(
        deadline: ContinuousClock.Instant,
        canProceed: @Sendable () async -> Bool
    ) async -> WakeOnLANError? {
        guard !Task.isCancelled, await canProceed() else {
            return .cancelled
        }
        guard ContinuousClock.now < deadline else {
            return .timedOut
        }
        return nil
    }

    func runProbeStep(
        _ targets: [WakeTarget],
        deadline: ContinuousClock.Instant,
        canProceed: @escaping @Sendable () async -> Bool
    ) async -> ProbeAttemptOutcome {
        guard !Task.isCancelled, await canProceed() else {
            return .terminal(.cancelled)
        }
        let outcome = await withTaskGroup(of: ProbeAttemptOutcome.self) { group in
            for target in targets {
                group.addTask { await probeLANHost(target, deadline: deadline, canProceed: canProceed) }
            }
            var result = ProbeAttemptOutcome.notYetReady
            for await outcome in group {
                switch outcome {
                case .ready:
                    group.cancelAll()
                    return outcome
                case .terminal:
                    result = outcome
                case .notYetReady:
                    break
                }
            }
            return result
        }
        if case .ready = outcome {
            guard !Task.isCancelled, await canProceed() else {
                return .terminal(.cancelled)
            }
        }
        return outcome
    }

    func waitForNextProbe(
        attempt: Int,
        intervalSeconds: TimeInterval,
        deadline: ContinuousClock.Instant
    ) async -> WakeOnLANError? {
        let remaining = Self.remainingSeconds(until: deadline)
        guard remaining > 0 else {
            return .timedOut
        }
        guard attempt < maxProbeAttempts else {
            return nil
        }
        let waitSeconds = min(intervalSeconds, remaining)
        do {
            try await sleep(.seconds(waitSeconds))
            return nil
        } catch {
            return .cancelled
        }
    }

    func sendMagicPacketBurst(
        macAddresses: [MACAddress],
        hasLocalNetwork: @Sendable () async -> Bool,
        canProceed: @Sendable () async -> Bool
    ) async -> Result<Int, WakeOnLANError> {
        var sentCount = 0
        for mac in macAddresses {
            guard !Task.isCancelled, await canProceed() else {
                return .failure(.cancelled)
            }
            guard await hasLocalNetwork() else {
                return .failure(.notOnLocalNetwork)
            }
            guard !Task.isCancelled, await canProceed() else {
                return .failure(.cancelled)
            }
            let liveTargets = broadcastTargets()
            guard !liveTargets.isEmpty else {
                return .failure(.notOnLocalNetwork)
            }
            guard !Task.isCancelled else {
                return .failure(.cancelled)
            }
            let packet = WakeOnLANPacket.buildMagicPacket(for: mac)
            do {
                try sendBroadcast(packet, liveTargets, WakeOnLANPacket.defaultPort)
                sentCount += 1
            } catch {
                switch error {
                case .permissionDenied:
                    return .failure(.localNetworkPermissionDenied)
                case .networkUnavailable:
                    return .failure(.notOnLocalNetwork)
                case let .sendFailed(code):
                    return .failure(.broadcastFailed("errno \(code)"))
                }
            }
        }
        return .success(sentCount)
    }

    func probeLANHost(
        _ wakeTarget: WakeTarget,
        deadline: ContinuousClock.Instant,
        canProceed: @Sendable () async -> Bool
    ) async -> ProbeAttemptOutcome {
        let remaining = Self.remainingSeconds(until: deadline)
        guard remaining > 0 else {
            return .terminal(.timedOut)
        }
        let resolveDeadline = ContinuousClock.now + .seconds(min(remaining, 2.0))
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: wakeTarget.host,
                deadline: resolveDeadline,
                using: hostAddressResolver
            )
        } catch {
            return .notYetReady
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: wakeTarget.route,
            port: wakeTarget.port,
            resolvedIPs: resolvedIPs
        ) else {
            return .notYetReady
        }

        for dialHost in target.dialHosts {
            guard !Task.isCancelled, await canProceed() else {
                return .terminal(.cancelled)
            }
            let dialRemaining = Self.remainingSeconds(until: deadline)
            guard dialRemaining > 0 else {
                return .terminal(.timedOut)
            }
            do throws(NetworkAdapterError) {
                try await probeHost(dialHost, target.port, wakeTarget.hostPublicKey, min(dialRemaining, 2.0))
                return .ready(wakeTarget.route)
            } catch .unauthorizedPeer {
                return .terminal(.authFailed)
            } catch let .protocolViolation(.unsupportedProtocolVersion(version)) {
                return .terminal(.protocolVersionMismatch(version))
            } catch {
                continue
            }
        }
        return .notYetReady
    }

    static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }
}
