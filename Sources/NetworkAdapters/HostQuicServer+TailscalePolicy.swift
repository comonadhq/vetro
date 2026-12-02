import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public extension HostQuicServer {
    func setTailscaleLocalAPIClient(_ client: (any TailscaleLocalAPIClient)?) async {
        tailscaleLocalAPIClient = client
        tailscaleLocalAPIGeneration &+= 1
        tailscalePolicyGeneration &+= 1
        let policyGeneration = tailscalePolicyGeneration
        let inFlightWhois = Array(activeWhoisTasks.values)
        activeWhoisTasks.removeAll()
        if client == nil {
            var channelsToClose: [QuicStreamChannel] = []
            for connection in trackedTailscaleConnections() {
                channelsToClose.append(contentsOf: evictTrackedSessionSynchronously(connection.id))
            }
            for whoisTask in inFlightWhois {
                whoisTask.cancel()
            }
            for channel in channelsToClose {
                await channel.close()
            }
            return
        }
        for whoisTask in inFlightWhois {
            whoisTask.cancel()
        }
        await revalidateTrackedTailscaleConnections(forPolicyGeneration: policyGeneration)
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy) async {
        tailscalePeerPolicy = policy
        tailscalePolicyGeneration &+= 1
        await revalidateTrackedTailscaleConnections(forPolicyGeneration: tailscalePolicyGeneration)
    }
}

extension HostQuicServer {
    func setReadyDeliverySender(
        _ sender: @escaping @Sendable (QuicStreamChannel, Data) async throws(NetworkAdapterError) -> Void
    ) {
        readyDeliverySender = sender
    }

    func disconnectDisplacedSessions(for publicKey: NoisePublicKey) async {
        let matchingIDs = displacedConnections.values
            .filter { $0.peerPublicKey == publicKey }
            .map(\.id)
        var channelsToClose: [QuicStreamChannel] = []
        for sessionID in matchingIDs {
            channelsToClose.append(contentsOf: evictTrackedSessionSynchronously(sessionID))
        }
        for channel in channelsToClose {
            await channel.close()
        }
    }

    func disconnectSessionIfTracked(_ sessionID: UUID) async {
        let channelsToClose = evictTrackedSessionSynchronously(sessionID)
        for channel in channelsToClose {
            await channel.close()
        }
    }

    func isTailscaleConnectionAllowedSynchronously(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard tailscaleLocalAPIClient != nil,
              connection.tailscaleLocalAPIGeneration == tailscaleLocalAPIGeneration
        else {
            return false
        }
        return isCachedTailscaleIdentityAllowed(connection)
    }

    func isTailscaleConnectionStillAuthorized(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard connection.tailscalePolicyGeneration == tailscalePolicyGeneration else {
            return false
        }
        return isTailscaleConnectionAllowedSynchronously(connection)
    }

    private func revalidateTrackedTailscaleConnections(forPolicyGeneration policyGeneration: UInt64) async {
        var pendingWhois: [ActiveConnection] = []
        var channelsToClose: [QuicStreamChannel] = []
        for connection in trackedTailscaleConnections() {
            if connection.remoteAddress != nil,
               tailscaleLocalAPIClient != nil,
               isCachedTailscaleIdentityAllowed(connection) {
                pendingWhois.append(connection)
            } else {
                channelsToClose.append(contentsOf: evictTrackedSessionSynchronously(connection.id))
            }
        }
        for channel in channelsToClose {
            await channel.close()
        }
        for connection in pendingWhois {
            await revalidateTailscaleConnection(connection, forPolicyGeneration: policyGeneration)
        }
    }

    private func evictTrackedSessionSynchronously(_ sessionID: UUID) -> [QuicStreamChannel] {
        liveSessionIDs.remove(sessionID)
        var channelsToClose: [QuicStreamChannel] = []
        if let active = activeConnection, active.id == sessionID {
            activeConnection = nil
            channelsToClose.append(active.channel)
        }
        if let displaced = displacedConnections.removeValue(forKey: sessionID) {
            channelsToClose.append(displaced.channel)
        }
        return channelsToClose
    }

    private func trackedTailscaleConnections() -> [ActiveConnection] {
        var result: [ActiveConnection] = []
        var seenIDs: Set<UUID> = []
        if let active = activeConnection, active.transportKind == .tailscaleDirect {
            result.append(active)
            seenIDs.insert(active.id)
        }
        for displaced in displacedConnections.values where displaced.transportKind == .tailscaleDirect {
            if seenIDs.insert(displaced.id).inserted {
                result.append(displaced)
            }
        }
        return result
    }

    private func trackedConnection(for sessionID: UUID) -> ActiveConnection? {
        if let active = activeConnection, active.id == sessionID {
            return active
        }
        return displacedConnections[sessionID]
    }

    private func revalidateTailscaleConnection(
        _ connection: ActiveConnection,
        forPolicyGeneration policyGeneration: UInt64
    ) async {
        guard let localAPI = tailscaleLocalAPIClient else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        guard !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id),
              let currentConnection = trackedConnection(for: connection.id)
        else {
            return
        }
        guard let remoteAddress = currentConnection.remoteAddress,
              isCachedTailscaleIdentityAllowed(currentConnection)
        else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        let localAPIGeneration = tailscaleLocalAPIGeneration
        let revalidationID = UUID()
        let timeout = whoisTimeoutSeconds
        let whoisTask = Task<TailscalePeerIdentity, any Error> {
            try await runWithTimeout(seconds: timeout) {
                try await localAPI.whois(remoteAddress: remoteAddress)
            }
        }
        activeWhoisTasks[revalidationID] = whoisTask
        defer {
            activeWhoisTasks.removeValue(forKey: revalidationID)
        }
        do {
            let peer = try await whoisTask.value
            guard tailscaleLocalAPIClient != nil else {
                await disconnectSessionIfTracked(connection.id)
                return
            }
            guard tailscaleLocalAPIGeneration == localAPIGeneration,
                  !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id)
            else {
                return
            }
            try tailscalePeerPolicy.authorize(peer)
            if tailscalePolicyGeneration == policyGeneration,
               tailscaleLocalAPIGeneration == localAPIGeneration {
                updateAuthorizedTailscaleIdentity(
                    peer,
                    policyGeneration: policyGeneration,
                    localAPIGeneration: localAPIGeneration,
                    for: connection.id
                )
            }
        } catch {
            if tailscaleLocalAPIClient == nil
                || (tailscaleLocalAPIGeneration == localAPIGeneration
                    && !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id)) {
                await disconnectSessionIfTracked(connection.id)
            }
        }
    }

    private func updateAuthorizedTailscaleIdentity(
        _ identity: TailscalePeerIdentity,
        policyGeneration: UInt64,
        localAPIGeneration: UInt64,
        for sessionID: UUID
    ) {
        if var active = activeConnection, active.id == sessionID {
            active.tailscalePeerIdentity = identity
            active.tailscalePolicyGeneration = policyGeneration
            active.tailscaleLocalAPIGeneration = localAPIGeneration
            activeConnection = active
        }
        if var displaced = displacedConnections[sessionID] {
            displaced.tailscalePeerIdentity = identity
            displaced.tailscalePolicyGeneration = policyGeneration
            displaced.tailscaleLocalAPIGeneration = localAPIGeneration
            displacedConnections[sessionID] = displaced
        }
    }

    private func connectionHasPolicyGenerationAtLeast(_ minimumGeneration: UInt64, sessionID: UUID) -> Bool {
        if let active = activeConnection, active.id == sessionID {
            return active.tailscalePolicyGeneration >= minimumGeneration
        }
        if let displaced = displacedConnections[sessionID] {
            return displaced.tailscalePolicyGeneration >= minimumGeneration
        }
        return false
    }

    private func isCachedTailscaleIdentityAllowed(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard let identity = connection.tailscalePeerIdentity else {
            return false
        }
        return (try? tailscalePeerPolicy.authorize(identity)) != nil
    }
}
