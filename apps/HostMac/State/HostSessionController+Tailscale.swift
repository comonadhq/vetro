import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    func refreshTailscaleRoute(expectedEpoch: UInt64? = nil) async {
        let epoch = expectedEpoch ?? hostingEpoch
        guard isHosting, let port = listeningPort, hostingEpoch == epoch else {
            return
        }
        guard let client = tailscaleLocalAPIClient else {
            tailscaleRoute = nil
            tailscaleStatusSummary = "Unavailable"
            return
        }
        do {
            let status = try await client.fetchSelfStatus()
            guard isHosting, hostingEpoch == epoch else {
                return
            }
            if let discovered = status.transportRoute(port: port) {
                tailscaleRoute = discovered
                tailscaleStatusSummary = discovered.canonicalString
            } else {
                tailscaleRoute = nil
                tailscaleStatusSummary = status.isRunning ? "No Tailscale IP" : status.backendState
            }
        } catch {
            guard isHosting, hostingEpoch == epoch else {
                return
            }
            tailscaleRoute = nil
            tailscaleStatusSummary = "Not running"
        }
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy) async {
        tailscalePeerPolicy = policy
        await server?.setTailscalePeerPolicy(policy)
    }

    func buildPairingRoutes(advertisedHost: String?, port: UInt16) throws -> [TransportRoute] {
        var routes: [TransportRoute] = []
        if let advertisedHost, !advertisedHost.isEmpty {
            let explicitRoute: TransportRoute = if TailscaleAddressClassifier.isTailscaleIPAddress(advertisedHost) {
                .tailscaleDirect(host: TailscaleAddressClassifier.normalizeIPAddress(advertisedHost), port: port)
            } else {
                try TransportRoute.parse("lan://\(formatAddressForURI(advertisedHost)):\(port)")
            }
            routes.append(explicitRoute)
        } else if let lanHost = lanAddressResolver(), !lanHost.isEmpty {
            let lanRoute = try TransportRoute.parse("lan://\(formatAddressForURI(lanHost)):\(port)")
            routes.append(lanRoute)
        }

        if let tailscaleRoute, !routes.contains(tailscaleRoute) {
            routes.append(tailscaleRoute)
        }
        return routes
    }

    func manualAddress(from routes: [TransportRoute], fallback: String?) -> String? {
        if let first = routes.first {
            switch first {
            case let .localNetwork(host, _), let .tailscaleDirect(host, _):
                return host
            case let .cloudflareNamedTunnel(hostname), let .cloudflareQuickTunnel(hostname):
                return hostname
            }
        }
        guard let fallback, !fallback.isEmpty else {
            return nil
        }
        return fallback
    }

    private func formatAddressForURI(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":"), !trimmed.hasPrefix("[") {
            return "[\(trimmed)]"
        }
        return trimmed
    }
}
