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
    func setTailscaleLocalAPIClient(_ client: (any TailscaleLocalAPIClient)?) {
        tailscaleLocalAPIClient = client
    }

    func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy) async {
        tailscalePeerPolicy = policy
        guard let active = activeConnection, active.transportKind == .tailscaleDirect else {
            return
        }
        let sessionID = active.id
        guard let remoteAddress = active.remoteAddress,
              let localAPI = tailscaleLocalAPIClient
        else {
            await disconnectActiveSessionIfMatching(sessionID)
            return
        }
        do {
            let timeout = whoisTimeoutSeconds
            let peer = try await runWithTimeout(seconds: timeout) {
                try await localAPI.whois(remoteAddress: remoteAddress)
            }
            try tailscalePeerPolicy.authorize(peer)
        } catch {
            await disconnectActiveSessionIfMatching(sessionID)
        }
    }
}

extension HostQuicServer {
    func disconnectActiveSessionIfMatching(_ sessionID: UUID) async {
        guard let active = activeConnection, active.id == sessionID else {
            return
        }
        activeConnection = nil
        await active.channel.close()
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
        guard let identity = routeContext.tailscalePeerIdentity else {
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
            remoteAddress: routeContext.remoteAddress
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
        do throws(NetworkAdapterError) {
            try await channel.sendRaw(readyBytes)
        } catch {
            liveSessionIDs.remove(sessionID)
            restorePreviousConnectionIfStillValid(
                previous,
                replacing: sessionID,
                acceptedEpoch: attempt.serverEpoch
            )
            throw error
        }
        guard activeConnection?.id == sessionID else {
            liveSessionIDs.remove(sessionID)
            throw .connectionClosed
        }
        if attempt.isPersistingPeer {
            committedPairingRevocationGenerations[attempt.peerPublicKey] = attempt.revocationGeneration
            removeSavedPairingAttempt(attemptID, for: attempt.peerPublicKey)
        }
        await previous?.channel.close()
        if activeConnection?.id != sessionID {
            liveSessionIDs.remove(sessionID)
        }
    }

    private func restorePreviousConnectionIfStillValid(
        _ previous: ActiveConnection?,
        replacing candidateSessionID: UUID,
        acceptedEpoch: UInt64
    ) {
        guard activeConnection?.id == candidateSessionID else {
            return
        }
        if let previous,
           liveSessionIDs.contains(previous.id),
           isServerEpochValid(acceptedEpoch),
           !isPeerRevoked(previous.peerPublicKey, since: previous.revocationGeneration) {
            activeConnection = previous
        } else {
            activeConnection = nil
        }
    }
}
