import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension WorkspaceStore {
    func handleIncomingAddresses(_ list: HostAddressList, token: UUID) async {
        guard activeSessionToken == token, let key = activeConnectedHostPublicKeyHex else {
            return
        }
        if let login = list.tailscaleNode?.signerLoginName, !PairingPayload.isValidSignerLoginName(login) {
            return
        }
        let sessionRoute = activeTransportRoute
        let now = clock()
        await enqueueHostKeychainOperation {
            try? await self.learnAddresses(of: key, from: list, sessionRoute: sessionRoute, unixSeconds: now)
        }
    }

    private func learnAddresses(
        of key: String,
        from list: HostAddressList,
        sessionRoute: TransportRoute?,
        unixSeconds: Int64
    ) async throws {
        let hosts = try await hostStore.loadHosts()
        guard let earlier = hosts.first(where: { $0.publicKeyHex == key }) else {
            return
        }
        let expected = try earlier.learning(from: list, sessionRoute: sessionRoute, unixSeconds: unixSeconds)
        let unused = CloudflareAuthStore.unusedHostnames(after: expected, insteadOf: earlier, in: hosts)
        try await cloudflareAuthStore.clearAuth(forHostnames: unused)
        bumpCloudflareOrphanClearEpoch(for: unused)
        guard let next = try await hostStore.learnAddresses(
            publicKeyHex: key,
            from: list,
            sessionRoute: sessionRoute,
            unixSeconds: unixSeconds
        ) else {
            return
        }
        if next.tailscaleRoute != earlier.tailscaleRoute || next.stableNodeID != earlier.stableNodeID {
            tailnetRouteTests[key] = nil
        }
        if let index = pairedHosts.firstIndex(where: { $0.publicKeyHex == key }) {
            pairedHosts[index] = next
        }
        if earlier.tailscaleRoute == nil, next.tailscaleRoute != nil {
            away.newInSession = key
        }
    }
}
