import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore

enum SavedAddress: Sendable {
    case found(DiscoveredLocalHost)
    case saved(TransportRoute)

    var route: TransportRoute {
        switch self {
        case let .found(host): host.route
        case let .saved(route): route
        }
    }
}

struct FailedAddress: Sendable {
    let index: Int
    let error: any Error
    var isUntried = false

    var strength: Int {
        guard !isUntried else {
            return -1
        }
        guard let error = error as? NetworkAdapterError, !error.isAddressReachabilityFailure else {
            return 0
        }
        return error.isDecisionOfTheHost ? 2 : 1
    }
}

extension DiscoveredLocalHost {
    var route: TransportRoute {
        .localNetwork(host: serviceName, port: port)
    }
}

extension PairedHostRecord {
    func discovered(in hosts: [DiscoveredLocalHost]) -> DiscoveredLocalHost? {
        let fingerprint = String(publicKeyHex.prefix(16))
        let savedRoutes = parsedRoutes
        return hosts.first { $0.hostPublicKeyFingerprint == fingerprint && !savedRoutes.contains($0.route) }
    }
}

extension ClientRouteDialer {
    func initialAddresses(context: InitialDialContext) -> [SavedAddress] {
        let routes = context.record.parsedRoutes
        if context.preferRemoteOverLocalNetwork, routes.contains(where: { !$0.isLocalNetwork }) {
            return routes.filter { !$0.isLocalNetwork }.map(SavedAddress.saved)
        }
        guard !context.preferRemoteOverLocalNetwork,
              let host = context.record.discovered(in: context.discoveredHosts)
        else {
            return routes.map(SavedAddress.saved)
        }
        return [.found(host)] + routes.map(SavedAddress.saved)
    }

    func dialFirstAnswer(
        of addresses: [SavedAddress],
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        let failures = Mutex<[FailedAddress]>([])
        let outcome = await OrderedRouteProbe.firstAnswer(
            of: addresses.map(\.route),
            remoteLimit: .seconds(15),
            isHostWideTerminal: isInitialDialFatal
        ) { index, deadline throws(NetworkAdapterError) in
            guard let candidate = await candidate(for: addresses[index], context: context.probe) else {
                if !Task.isCancelled {
                    failures.withLock { $0.append(untried(addresses[index].route, at: index, context: context)) }
                }
                throw .connectionFailed("The address has no target.")
            }
            do throws(NetworkAdapterError) {
                _ = try await probeCandidate(candidate, deadline: deadline, context: context.probe)
            } catch {
                if !Task.isCancelled {
                    failures.withLock { $0.append(FailedAddress(index: index, error: error)) }
                }
                throw error
            }
        }
        let failed = failures.withLock { $0 }
        switch outcome {
        case let .selected(index, _, remainingIndices):
            return try await dial(addresses, at: [index] + remainingIndices, after: failed, context: context)
        case let .terminal(error):
            throw error
        case .exhausted:
            return try await dial(addresses, at: [], after: failed, context: context)
        case .cancelled:
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
    }

    func dial(
        _ addresses: [SavedAddress],
        at indices: [Int]? = nil,
        after earlier: [FailedAddress],
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        var failures = earlier
        for index in indices ?? Array(addresses.indices) {
            switch try await attempt(addresses[index], context: context) {
            case let .connected(sas, route):
                return (sas, route)
            case let .failed(error):
                failures.append(FailedAddress(index: index, error: error))
            case .unresolvable:
                failures.append(untried(addresses[index].route, at: index, context: context))
            }
        }
        throw ConnectionProblem.best(of: failures)
            ?? ClientPairingError.transportFailed(ConnectionProblem.noAddress)
    }

    private func candidate(for address: SavedAddress, context: ProbeContext) async -> RankedCandidate? {
        switch address {
        case let .found(host):
            return RankedCandidate(route: address.route, isBonjour: true, target: .bonjour(host))
        case let .saved(route):
            if route.isTailscale {
                await waitForTailscale()
            }
            guard case let .candidate(candidate) = await resolveFailoverCandidate(route, context: context) else {
                return nil
            }
            return candidate
        }
    }

    private func untried(_ route: TransportRoute, at index: Int, context: InitialDialContext) -> FailedAddress {
        FailedAddress(
            index: index,
            error: ClientPairingError.transportFailed(ConnectionProblem.noAnswer(at: route)),
            isUntried: route.isTailscale && !context.hasTailscaleSignIn
        )
    }
}
