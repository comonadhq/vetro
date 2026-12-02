import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public enum PeerTransportKind: Equatable, Sendable {
    case localNetwork
    case tailscaleDirect
}

public struct AuthenticatedPeerSession: Sendable {
    public let sessionID: UUID
    public let peerID: String
    public let peerPublicKey: NoisePublicKey
    public let shortAuthenticationString: String
    public let wasNewlyPaired: Bool
    public let sessionState: SessionStateMachine
    public let transportKind: PeerTransportKind

    public init(
        sessionID: UUID,
        peerID: String,
        peerPublicKey: NoisePublicKey,
        shortAuthenticationString: String,
        wasNewlyPaired: Bool,
        sessionState: SessionStateMachine,
        transportKind: PeerTransportKind = .localNetwork
    ) {
        self.sessionID = sessionID
        self.peerID = peerID
        self.peerPublicKey = peerPublicKey
        self.shortAuthenticationString = shortAuthenticationString
        self.wasNewlyPaired = wasNewlyPaired
        self.sessionState = sessionState
        self.transportKind = transportKind
    }
}

struct PeerRouteContext: Sendable {
    let transportKind: PeerTransportKind
    let remoteAddress: String?
    let acceptedEpoch: UInt64
    let tailscalePeerIdentity: TailscalePeerIdentity?
}

public extension HostQuicServer {
    func setTailscaleLocalAPIClient(_ client: (any TailscaleLocalAPIClient)?) async {
        tailscaleLocalAPIClient = client
        guard client == nil else {
            return
        }
        tailscalePolicyGeneration &+= 1
        let inFlightWhois = Array(activeWhoisTasks.values)
        activeWhoisTasks.removeAll()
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
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy) async {
        tailscalePeerPolicy = policy
        tailscalePolicyGeneration &+= 1
        let policyGeneration = tailscalePolicyGeneration
        var pendingWhois: [ActiveConnection] = []
        var channelsToClose: [QuicStreamChannel] = []
        for connection in trackedTailscaleConnections() {
            if connection.remoteAddress != nil,
               tailscaleLocalAPIClient != nil,
               isTailscaleConnectionAllowedSynchronously(connection) {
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
              isTailscaleConnectionAllowedSynchronously(currentConnection)
        else {
            await disconnectSessionIfTracked(connection.id)
            return
        }
        do {
            let timeout = whoisTimeoutSeconds
            let peer = try await runWithTimeout(seconds: timeout) {
                try await localAPI.whois(remoteAddress: remoteAddress)
            }
            guard tailscaleLocalAPIClient != nil else {
                await disconnectSessionIfTracked(connection.id)
                return
            }
            guard !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id) else {
                return
            }
            try tailscalePeerPolicy.authorize(peer)
            if tailscalePolicyGeneration == policyGeneration {
                updateAuthorizedTailscaleIdentity(peer, policyGeneration: policyGeneration, for: connection.id)
            }
        } catch {
            if tailscaleLocalAPIClient == nil
                || !connectionHasPolicyGenerationAtLeast(policyGeneration + 1, sessionID: connection.id) {
                await disconnectSessionIfTracked(connection.id)
            }
        }
    }

    private func updateAuthorizedTailscaleIdentity(
        _ identity: TailscalePeerIdentity,
        policyGeneration: UInt64,
        for sessionID: UUID
    ) {
        if var active = activeConnection, active.id == sessionID {
            active.tailscalePeerIdentity = identity
            active.tailscalePolicyGeneration = policyGeneration
            activeConnection = active
        }
        if var displaced = displacedConnections[sessionID] {
            displaced.tailscalePeerIdentity = identity
            displaced.tailscalePolicyGeneration = policyGeneration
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

    private func isTailscaleConnectionAllowedSynchronously(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard tailscaleLocalAPIClient != nil, let identity = connection.tailscalePeerIdentity else {
            return false
        }
        return (try? tailscalePeerPolicy.authorize(identity)) != nil
    }

    private func isTailscaleConnectionStillAuthorized(_ connection: ActiveConnection) -> Bool {
        guard connection.transportKind == .tailscaleDirect else {
            return true
        }
        guard connection.tailscalePolicyGeneration == tailscalePolicyGeneration else {
            return false
        }
        return isTailscaleConnectionAllowedSynchronously(connection)
    }

    func authorizeTailscalePeer(
        remoteAddress: String?,
        acceptedEpoch: UInt64,
        channelID: UUID,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> PeerRouteContext {
        guard let remoteAddress, TailscaleAddressClassifier.isTailscaleIPAddress(remoteAddress) else {
            return PeerRouteContext(
                transportKind: .localNetwork,
                remoteAddress: remoteAddress.map { TailscaleAddressClassifier.normalizeIPAddress($0) },
                acceptedEpoch: acceptedEpoch,
                tailscalePeerIdentity: nil
            )
        }
        let normalizedIP = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        guard let localAPI = tailscaleLocalAPIClient else {
            throw .tailscaleLocalAPIUnavailable("Tailscale LocalAPI is not configured on Host")
        }
        let timeout = whoisTimeoutSeconds
        let whoisTask = Task<TailscalePeerIdentity, any Error> {
            try await runWithTimeout(seconds: timeout) {
                try await localAPI.whois(remoteAddress: normalizedIP)
            }
        }
        activeWhoisTasks[channelID] = whoisTask
        await channel.setDisconnectHandler {
            whoisTask.cancel()
        }
        defer {
            activeWhoisTasks.removeValue(forKey: channelID)
        }
        let identity: TailscalePeerIdentity
        do {
            identity = try await whoisTask.value
        } catch let adapterError as NetworkAdapterError {
            await channel.setDisconnectHandler(nil)
            switch adapterError {
            case .tailscalePeerDenied, .tailscaleLocalAPIUnavailable:
                throw adapterError
            default:
                throw .tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI could not verify peer")
            }
        } catch {
            await channel.setDisconnectHandler(nil)
            throw .tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI could not verify peer")
        }
        await channel.setDisconnectHandler(nil)
        try ensureServerEpochValid(acceptedEpoch)
        do {
            try tailscalePeerPolicy.authorize(identity)
        } catch {
            throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        }
        return PeerRouteContext(
            transportKind: .tailscaleDirect,
            remoteAddress: normalizedIP,
            acceptedEpoch: acceptedEpoch,
            tailscalePeerIdentity: identity
        )
    }

    func ensureTailscalePolicyAllows(_ routeContext: PeerRouteContext) throws(NetworkAdapterError) {
        guard routeContext.transportKind == .tailscaleDirect else {
            return
        }
        guard tailscaleLocalAPIClient != nil, let identity = routeContext.tailscalePeerIdentity else {
            throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        }
        do {
            try tailscalePeerPolicy.authorize(identity)
        } catch {
            throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        }
    }

    func authenticateProbePeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) {
        let responderResult = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: .ik,
            preSharedKey: nil,
            noiseMessage1: noiseMessage1
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        try ensurePeerNotRevoking(remoteKey)
        let expectedRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        let peers = try await peerStore.loadPeers()
        let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
        guard responderResult.transport.isRemoteStaticAuthorized(in: allowedKeys) else {
            throw .unauthorizedPeer
        }
        try ensureServerEpochValid(routeContext.acceptedEpoch)
        try ensureTailscalePolicyAllows(routeContext)
        guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
            throw .unauthorizedPeer
        }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendRaw(message2Bytes)

        var transport = responderResult.transport
        try await verifyClientHandshakeConfirmation(on: channel, transport: &transport)
        try ensureServerEpochValid(routeContext.acceptedEpoch)
        try ensureTailscalePolicyAllows(routeContext)
        guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
            throw .unauthorizedPeer
        }
        let readyBytes = try encodeServerHandshakeReady(transport: &transport)
        try await channel.sendRaw(readyBytes)
    }

    func installActiveSession(
        attemptID: UUID,
        peerID: String,
        routeContext: PeerRouteContext,
        transport: inout TransportSession,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        try ensurePendingAttemptValid(attemptID)
        try ensureTailscalePolicyAllows(routeContext)
        guard let attempt = pendingHandshakes[attemptID] else {
            throw .unauthorizedPeer
        }
        var machine = SessionStateMachine()
        do {
            try machine.completeHandshake(peerID: peerID, inputEnabled: defaultInputEnabled)
        } catch {
            throw .protocolViolation(error)
        }
        let remoteKey = transport.remoteStaticPublicKey
        let previous = activeConnection
        if let existing = previous {
            guard existing.peerPublicKey == remoteKey else {
                throw .hostBusy
            }
        }
        let readyBytes = try encodeServerHandshakeReady(transport: &transport)
        let sessionID = UUID()
        activeConnection = ActiveConnection(
            id: sessionID,
            peerPublicKey: remoteKey,
            revocationGeneration: attempt.revocationGeneration,
            channel: channel,
            transport: transport,
            stateMachine: machine,
            shortAuthenticationString: transport.shortAuthenticationString,
            transportKind: routeContext.transportKind,
            remoteAddress: routeContext.remoteAddress,
            tailscalePeerIdentity: routeContext.tailscalePeerIdentity,
            tailscalePolicyGeneration: tailscalePolicyGeneration
        )
        liveSessionIDs.insert(sessionID)
        try await deliverReadyAndFinalize(
            readyBytes: readyBytes,
            sessionID: sessionID,
            previous: previous,
            attemptID: attemptID,
            on: channel
        )
        return AuthenticatedPeerSession(
            sessionID: sessionID,
            peerID: peerID,
            peerPublicKey: remoteKey,
            shortAuthenticationString: transport.shortAuthenticationString,
            wasNewlyPaired: attempt.isPersistingPeer,
            sessionState: machine,
            transportKind: routeContext.transportKind
        )
    }

    private func deliverReadyAndFinalize(
        readyBytes: Data,
        sessionID: UUID,
        previous: ActiveConnection?,
        attemptID: UUID,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) {
        guard let attempt = pendingHandshakes[attemptID] else {
            liveSessionIDs.remove(sessionID)
            throw .unauthorizedPeer
        }
        if let previous {
            displacedConnections[previous.id] = previous
        }
        defer {
            if let previous {
                displacedConnections.removeValue(forKey: previous.id)
            }
        }
        do throws(NetworkAdapterError) {
            try await readyDeliverySender(channel, readyBytes)
        } catch {
            liveSessionIDs.remove(sessionID)
            await restorePreviousConnectionIfStillValid(
                previous,
                replacing: sessionID,
                acceptedEpoch: attempt.serverEpoch
            )
            throw error
        }
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            await disconnectSessionIfTracked(sessionID)
            if let previous {
                await disconnectSessionIfTracked(previous.id)
            }
            throw .connectionClosed
        }
        if attempt.isPersistingPeer {
            committedPairingRevocationGenerations[attempt.peerPublicKey] = attempt.revocationGeneration
            removeSavedPairingAttempt(attemptID, for: attempt.peerPublicKey)
        }
        if let previous {
            displacedConnections.removeValue(forKey: previous.id)
            liveSessionIDs.remove(previous.id)
            await previous.channel.close()
        }
        if activeConnection?.id != sessionID {
            liveSessionIDs.remove(sessionID)
        }
    }

    private func restorePreviousConnectionIfStillValid(
        _ previous: ActiveConnection?,
        replacing candidateSessionID: UUID,
        acceptedEpoch: UInt64
    ) async {
        guard activeConnection?.id == candidateSessionID else {
            if let previous, displacedConnections.removeValue(forKey: previous.id) != nil {
                liveSessionIDs.remove(previous.id)
                await previous.channel.close()
            }
            return
        }
        guard let previous else {
            activeConnection = nil
            return
        }
        let latestPrevious = displacedConnections.removeValue(forKey: previous.id)
        if let latestPrevious,
           liveSessionIDs.contains(latestPrevious.id),
           isServerEpochValid(acceptedEpoch),
           !isPeerRevoked(latestPrevious.peerPublicKey, since: latestPrevious.revocationGeneration),
           isTailscaleConnectionStillAuthorized(latestPrevious) {
            activeConnection = latestPrevious
        } else {
            liveSessionIDs.remove(previous.id)
            activeConnection = nil
            await previous.channel.close()
        }
    }
}
