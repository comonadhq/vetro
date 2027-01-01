import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

let unprovenTailnetChecksThatEndASession = 15

enum TailnetPeerVerdict {
    case allowed(TailscalePeerIdentity)
    case denied
    case unproven
}

private enum TailnetRecheckReason {
    case policyChange
    case statusRead
}

public struct InstalledTailscalePeerPolicy: Equatable, Sendable {
    let policyGeneration: UInt64
    let pendingConnectionIDs: [UUID]
}

public extension HostSessionArbiter {
    /// Replaces the whois source and the Tailscale user who signed the Host node in.
    /// Each tracked tailnet Session ends, so a Session of an earlier signer never outlives a new sign-in.
    func setTailnetPeerVerifier(_ verifier: (any TailnetPeerVerifier)?, signerLoginName: String? = nil) async {
        tailnetPeerVerifier = verifier
        tailnetSignerLoginName = signerLoginName
        tailscaleLocalAPIGeneration &+= 1
        tailscalePolicyGeneration &+= 1
        let inFlightWhois = Array(activeWhoisTasks.values)
        activeWhoisTasks.removeAll()
        var sessionsToClose: [ActiveConnection] = []
        for connection in trackedTailscaleConnections() {
            sessionsToClose.append(contentsOf: evictTrackedSessionSynchronously(connection.id))
        }
        for whoisTask in inFlightWhois {
            whoisTask.cancel()
        }
        await endWordLine { $0.route.transportKind == .tailscaleDirect }
        for session in sessionsToClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
    }

    func installTailscalePeerPolicy(_ policy: TailscalePeerPolicy?) async -> InstalledTailscalePeerPolicy {
        tailscalePeerPolicy = policy
        tailscalePolicyGeneration &+= 1
        let generation = tailscalePolicyGeneration
        var pendingConnectionIDs: [UUID] = []
        var sessionsToClose: [ActiveConnection] = []
        for connection in trackedTailscaleConnections() {
            if connection.remoteAddress != nil,
               isTailscaleConnectionAllowedSynchronously(connection) {
                pendingConnectionIDs.append(connection.id)
            } else {
                sessionsToClose.append(contentsOf: evictTrackedSessionSynchronously(connection.id))
            }
        }
        await endWordLine { $0.route.transportKind == .tailscaleDirect }
        for session in sessionsToClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
        return InstalledTailscalePeerPolicy(
            policyGeneration: generation,
            pendingConnectionIDs: pendingConnectionIDs
        )
    }

    func revalidateTailscaleConnections(after installed: InstalledTailscalePeerPolicy) async {
        for sessionID in installed.pendingConnectionIDs {
            guard let connection = trackedConnection(for: sessionID) else {
                continue
            }
            await revalidateTailscaleConnection(
                connection,
                forPolicyGeneration: installed.policyGeneration,
                reason: .policyChange
            )
        }
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy?) async {
        let installed = await installTailscalePeerPolicy(policy)
        await revalidateTailscaleConnections(after: installed)
    }
}

struct TailnetIngressInput: Equatable, Sendable {
    let ingress: HostQuicIngressKind
    let remoteAddress: String?
}

enum TailnetIngressDecision: Equatable, Sendable {
    case localNetwork(normalizedRemoteAddress: String?)
    case verifyEmbeddedTailnetPeer(normalizedIP: String)
    case rejectTailnetPeer(reason: String)
}

struct IncomingTailscaleAuthorization: Sendable {
    let ingress: HostQuicIngressKind
    let remoteAddress: String?
    let listenerID: UUID
    let acceptedEpoch: UInt64
    let channelID: UUID
}

func classifyTailnetIngress(_ input: TailnetIngressInput) -> TailnetIngressDecision {
    let normalized = input.remoteAddress.map { TailscaleAddressClassifier.normalizeIPAddress($0) }
    let isTailscaleIP = normalized.map { TailscaleAddressClassifier.isTailscaleIPAddress($0) } ?? false
    switch input.ingress {
    case .tailnetRelay:
        guard let normalized, isTailscaleIP else {
            return .rejectTailnetPeer(reason: "the relay flow has no tailnet peer")
        }
        return .verifyEmbeddedTailnetPeer(normalizedIP: normalized)
    case .network:
        if isTailscaleIP {
            return .rejectTailnetPeer(reason: "Tailscale-range peer must connect through the embedded Tailnet relay")
        }
        return .localNetwork(normalizedRemoteAddress: normalized)
    }
}

extension HostSessionArbiter {
    var tailnetPeerAdmission: TailnetSignerPolicy {
        TailnetSignerPolicy(signerLoginName: tailnetSignerLoginName, otherPeersOptIn: tailscalePeerPolicy)
    }

    func recheckTailnetPeers() async {
        for connection in trackedTailscaleConnections() {
            await revalidateTailscaleConnection(
                connection,
                forPolicyGeneration: tailscalePolicyGeneration,
                reason: .statusRead
            )
        }
        await recheckTailnetPeerOfWordLine()
    }

    func authorizeTailscalePeer(
        _ request: IncomingTailscaleAuthorization,
        on channel: any HostSessionWireChannel
    ) async throws(IncomingRejection) -> PeerRouteContext {
        let normalizedIP: String
        switch classifyTailnetIngress(
            TailnetIngressInput(ingress: request.ingress, remoteAddress: request.remoteAddress)
        ) {
        case let .localNetwork(normalizedRemoteAddress):
            return PeerRouteContext(
                listenerID: request.listenerID,
                acceptedEpoch: request.acceptedEpoch,
                transportKind: .localNetwork,
                remoteAddress: normalizedRemoteAddress,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: false
            )
        case let .rejectTailnetPeer(reason):
            throw .peerRejected(.tailscalePeerDenied(reason))
        case let .verifyEmbeddedTailnetPeer(ip):
            normalizedIP = ip
        }
        guard let verifier = tailnetPeerVerifier else {
            throw .handshakeFailed(.tailscaleLocalAPIUnavailable("Tailscale LocalAPI is not configured on Host"))
        }
        let localAPIGeneration = tailscaleLocalAPIGeneration
        let identity = try await performWhoisLookup(
            verifier: verifier,
            normalizedIP: normalizedIP,
            channelID: request.channelID,
            on: channel
        )
        do throws(NetworkAdapterError) {
            try ensureListenerEpochValid(listenerID: request.listenerID, epoch: request.acceptedEpoch)
        } catch {
            throw .handshakeFailed(error)
        }
        guard tailnetPeerVerifier != nil, tailscaleLocalAPIGeneration == localAPIGeneration else {
            throw .handshakeFailed(.tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI could not verify peer"))
        }
        do {
            try tailnetPeerAdmission.authorize(identity)
        } catch {
            throw .peerRejected(.tailscalePeerDenied("remote Tailscale peer denied by host policy"))
        }
        return PeerRouteContext(
            listenerID: request.listenerID,
            acceptedEpoch: request.acceptedEpoch,
            transportKind: .tailscaleDirect,
            remoteAddress: normalizedIP,
            tailscalePeerIdentity: identity,
            tailscaleLocalAPIGeneration: localAPIGeneration,
            requiresQuickTunnelApproval: false
        )
    }

    func writeTailnetNodeID(
        of routeContext: PeerRouteContext,
        _ write: () async throws(NetworkAdapterError) -> Void
    ) async throws(NetworkAdapterError) {
        try ensureTailscalePolicyAllows(routeContext)
        let writeID = UUID()
        tailnetNodeIDWriteWaiters[writeID] = []
        defer {
            for waiter in tailnetNodeIDWriteWaiters.removeValue(forKey: writeID) ?? [] {
                waiter.resume()
            }
        }
        try await write()
    }

    func untilTailnetNodeIDWritesEnd() async {
        for writeID in Array(tailnetNodeIDWriteWaiters.keys) where tailnetNodeIDWriteWaiters[writeID] != nil {
            await withCheckedContinuation { tailnetNodeIDWriteWaiters[writeID]?.append($0) }
        }
    }

    func ensureTailscalePolicyAllows(_ routeContext: PeerRouteContext) throws(NetworkAdapterError) {
        guard routeContext.transportKind == .tailscaleDirect else {
            return
        }
        guard tailnetPeerVerifier != nil,
              routeContext.tailscaleLocalAPIGeneration == tailscaleLocalAPIGeneration,
              let identity = routeContext.tailscalePeerIdentity
        else {
            throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        }
        do {
            try tailnetPeerAdmission.authorize(identity)
        } catch {
            throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        }
    }

    func isTailscaleConnectionAllowedSynchronously(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard tailnetPeerVerifier != nil,
              connection.tailscaleLocalAPIGeneration == tailscaleLocalAPIGeneration,
              let identity = connection.tailscalePeerIdentity
        else {
            return false
        }
        return (try? tailnetPeerAdmission.authorize(identity)) != nil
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

    private func performWhoisLookup(
        verifier: any TailnetPeerVerifier,
        normalizedIP: String,
        channelID: UUID,
        on channel: any HostSessionWireChannel
    ) async throws(IncomingRejection) -> TailscalePeerIdentity {
        let timeout = whoisTimeoutSeconds
        let whoisTask = Task<TailscalePeerIdentity, any Error> {
            try await runWithTimeout(seconds: timeout) {
                try await verifier.whois(remoteAddress: normalizedIP)
            }
        }
        activeWhoisTasks[channelID] = whoisTask
        await channel.setDisconnectHandler {
            whoisTask.cancel()
        }
        defer {
            activeWhoisTasks.removeValue(forKey: channelID)
        }
        let lookup = await whoisTask.result
        await channel.setDisconnectHandler(nil)
        do {
            return try lookup.get()
        } catch let NetworkAdapterError.tailscalePeerDenied(reason) {
            throw .peerRejected(.tailscalePeerDenied(reason))
        } catch let NetworkAdapterError.tailscaleLocalAPIUnavailable(reason) {
            throw .handshakeFailed(.tailscaleLocalAPIUnavailable(reason))
        } catch {
            throw .handshakeFailed(.tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI could not verify peer"))
        }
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
        forPolicyGeneration policyGeneration: UInt64,
        reason: TailnetRecheckReason
    ) async {
        guard let verifier = tailnetPeerVerifier else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        guard !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id),
              let currentConnection = trackedConnection(for: connection.id)
        else {
            return
        }
        guard let remoteAddress = currentConnection.remoteAddress,
              isTailscaleConnectionAllowedSynchronously(currentConnection)
        else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        let localAPIGeneration = tailscaleLocalAPIGeneration
        let lookup = await lookUpTailnetPeerAgain(verifier: verifier, remoteAddress: remoteAddress)
        guard tailnetPeerVerifier != nil else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        guard tailscaleLocalAPIGeneration == localAPIGeneration,
              !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id)
        else {
            return
        }
        switch (tailnetPeerVerdict(lookup), reason) {
        case let (.allowed(peer), _):
            guard tailscalePolicyGeneration == policyGeneration else {
                return
            }
            updateTrackedConnection(connection.id) { tracked in
                tracked.tailscalePeerIdentity = peer
                tracked.tailscalePolicyGeneration = policyGeneration
                tracked.tailscaleLocalAPIGeneration = localAPIGeneration
                tracked.unprovenTailnetChecksInARow = 0
            }
        case (.denied, _), (.unproven, .policyChange):
            await disconnectSessionIfTracked(connection.id)
        case (.unproven, .statusRead):
            updateTrackedConnection(connection.id) { $0.unprovenTailnetChecksInARow += 1 }
            let checksInARow = trackedConnection(for: connection.id)?.unprovenTailnetChecksInARow ?? 0
            if checksInARow >= unprovenTailnetChecksThatEndASession {
                await disconnectSessionIfTracked(connection.id)
            }
        }
    }

    func lookUpTailnetPeerAgain(
        verifier: any TailnetPeerVerifier,
        remoteAddress: String
    ) async -> Result<TailscalePeerIdentity, any Error> {
        let lookupID = UUID()
        let timeout = whoisTimeoutSeconds
        let whoisTask = Task<TailscalePeerIdentity, any Error> {
            try await runWithTimeout(seconds: timeout) {
                try await verifier.whois(remoteAddress: remoteAddress)
            }
        }
        activeWhoisTasks[lookupID] = whoisTask
        defer {
            activeWhoisTasks.removeValue(forKey: lookupID)
        }
        return await whoisTask.result
    }

    func tailnetPeerVerdict(_ lookup: Result<TailscalePeerIdentity, any Error>) -> TailnetPeerVerdict {
        switch lookup {
        case let .success(peer):
            do {
                try tailnetPeerAdmission.authorize(peer)
                return .allowed(peer)
            } catch .tailscalePeerOffline {
                return .unproven
            } catch {
                return .denied
            }
        case .failure(NetworkAdapterError.tailscalePeerDenied):
            return .denied
        case .failure:
            return .unproven
        }
    }

    private func updateTrackedConnection(_ sessionID: UUID, _ update: (inout ActiveConnection) -> Void) {
        if var active = activeConnection, active.id == sessionID {
            update(&active)
            activeConnection = active
        }
        if var displaced = displacedConnections[sessionID] {
            update(&displaced)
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
}
