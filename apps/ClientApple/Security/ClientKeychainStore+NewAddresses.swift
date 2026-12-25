import CoreProtocol
import Foundation
import TransportCore

extension PairedHostRecord {
    func timeAdded(of route: TransportRoute) -> Int64? {
        addressTimes[route.canonicalString]
    }

    func learning(
        from list: HostAddressList,
        sessionRoute: TransportRoute?,
        unixSeconds: Int64
    ) throws(TransportError) -> Self {
        let routes = parsedRoutes
        let saved = SavedHostAddresses(routes: routes, tailscaleNode: tailscaleNode)
        let typedRoute = typedEndpoint.flatMap { try? QRScannerAdapter.parseTransportRoute($0) }
        let next = try saved.updated(with: list, sessionRoute: sessionRoute, typedRoute: typedRoute)
        guard next.routes != routes || next.tailscaleNode != saved.tailscaleNode else {
            return self
        }
        let hasSameNodeRoute = next.routes.first(where: \.isTailscale) == tailscaleRoute
        var times: [String: Int64] = [:]
        for route in next.routes {
            times[route.canonicalString] = routes.contains(route) ? timeAdded(of: route) : unixSeconds
        }
        return replacingAddresses(
            next,
            keepsNodeFields: next.tailscaleNode == nil && hasSameNodeRoute,
            times: times
        )
    }

    func addressTimes(after firstPairing: PairedHostRecord) -> [String: Int64] {
        let known = firstPairing.parsedRoutes
        var times: [String: Int64] = [:]
        for route in parsedRoutes {
            times[route.canonicalString] = known.contains(route)
                ? firstPairing.timeAdded(of: route)
                : timeAdded(of: route)
        }
        return times
    }

    private var tailscaleNode: HostTailscaleNode? {
        guard let stableNodeID, let signerLoginName else {
            return nil
        }
        return try? HostTailscaleNode(stableNodeID: stableNodeID, signerLoginName: signerLoginName)
    }
}

extension [PairedHostRecord] {
    func stableNodeID(for route: TailnetRoute) -> TailnetStableNodeID? {
        let nodeIDs = Set(filter { $0.tailnetRoute == route }.map(\.stableNodeID))
        guard nodeIDs.count == 1, let nodeID = nodeIDs.first.flatMap(\.self) else {
            return nil
        }
        return try? TailnetStableNodeID(validating: nodeID)
    }
}

extension PairedHostStore {
    func learnAddresses(
        publicKeyHex: String,
        from list: HostAddressList,
        sessionRoute: TransportRoute?,
        unixSeconds: Int64
    ) throws -> PairedHostRecord? {
        var hosts = try loadHosts()
        guard let index = hosts.firstIndex(where: { $0.publicKeyHex == publicKeyHex }) else {
            return nil
        }
        let next = try hosts[index].learning(from: list, sessionRoute: sessionRoute, unixSeconds: unixSeconds)
        guard next != hosts[index] else {
            return nil
        }
        hosts[index] = next
        try persist(hosts)
        return next
    }
}
