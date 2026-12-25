import CoreProtocol
import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    var currentAddressList: HostAddressList? {
        guard let listeningPort,
              let routes = try? buildPairingRoutes(advertisedHost: nil, port: listeningPort)
        else {
            return nil
        }
        let usable = routes.filter(\.isForAPhone)
        let presentKinds = usable.reduce(into: HostAddressKinds()) { $0.formUnion($1.kindThatCanPause) }
        let node = tailnetAdvert.flatMap { advert in
            try? HostTailscaleNode(stableNodeID: advert.stableNodeID.rawValue, signerLoginName: advert.signerLoginName)
        }
        return try? HostAddressList(
            addresses: usable.map(\.canonicalString),
            pausedKinds: ownedAddressKinds.subtracting(presentKinds),
            tailscaleNode: node
        )
    }

    private var ownedAddressKinds: HostAddressKinds {
        var kinds: HostAddressKinds = .localNetwork
        if tailnetSettings.hasStoredSignIn {
            kinds.insert(.tailscale)
        }
        if cloudflareState.ownsNamedTunnel {
            kinds.insert(.tunnel)
        }
        return kinds
    }

    func followNewAddresses(sessionID: UUID, on host: HostSessionArbiter) async {
        guard await host.negotiatedFeatures(for: sessionID)?.contains(.newAddresses) == true else {
            return
        }
        Task { [weak self, addressCheckDelay] in
            while await self?.publishNewAddresses(sessionID: sessionID, on: host) == true {
                try? await Task.sleep(for: addressCheckDelay)
            }
        }
    }

    private func publishNewAddresses(sessionID: UUID, on host: HostSessionArbiter) async -> Bool {
        guard isHosting, activeSessionID == sessionID else {
            return false
        }
        if let list = currentAddressList, list != surfaceState.lastSentAddresses {
            surfaceState.lastSentAddresses = list
            await sendControl(.hostAddresses(list), sessionID: sessionID, on: host)
        }
        return true
    }
}

private extension TransportRoute {
    var isForAPhone: Bool {
        guard case let .localNetwork(host, _) = self else {
            return true
        }
        return HostNetworkAddressResolver.isPrivateLANAddress(host)
    }
}
