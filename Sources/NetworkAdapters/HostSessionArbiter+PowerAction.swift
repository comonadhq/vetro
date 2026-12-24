import CoreProtocol
import CryptoNoise
import Foundation

public struct ShortPowerActionRequest: Sendable {
    public typealias AuthorizedCall = @Sendable (@Sendable () -> Bool?) async -> PowerCallOutcome

    public let requestID: UUID
    public let action: PowerActionKind
    public let peerPublicKey: NoisePublicKey
    public let transportKind: PeerTransportKind
    public let performIfAuthorized: AuthorizedCall

    public init(
        requestID: UUID,
        action: PowerActionKind,
        peerPublicKey: NoisePublicKey,
        transportKind: PeerTransportKind,
        performIfAuthorized: @escaping AuthorizedCall
    ) {
        self.requestID = requestID
        self.action = action
        self.peerPublicKey = peerPublicKey
        self.transportKind = transportKind
        self.performIfAuthorized = performIfAuthorized
    }
}

extension HostSessionWireChannel {
    func readEncryptedFrame(maxCiphertextBytes: Int) async throws(NetworkAdapterError) -> Data {
        let ciphertext = try await readEncryptedFrame()
        guard ciphertext.count <= maxCiphertextBytes else {
            throw .messageTooLarge(maxBytes: maxCiphertextBytes, actual: ciphertext.count)
        }
        return ciphertext
    }
}

extension HostSessionArbiter {
    public static let maxPowerActionPlaintextBytes = 1024
    public static let maxPowerActionCiphertextBytes = maxPowerActionPlaintextBytes + CipherState.tagByteCount
    public static let defaultMaxConcurrentPowerActions = 8

    public func setPowerActionHandler(_ handler: PowerActionHandler?) {
        powerActionHandler = handler
    }

    func setMaxPendingFrameActionsForTesting(_ limit: Int) {
        maxPendingFrameActions = max(1, limit)
    }

    func setMaxConcurrentPowerActionsForTesting(_ limit: Int) {
        maxConcurrentPowerActions = max(1, limit)
    }

    func runArbiterNoiseHandshake(
        mode: HandshakeWireMode,
        preSharedKey: NoisePreSharedKey? = nil,
        noiseMessage1: Data,
        deriveMediaSubsession: Bool = false
    ) throws(NetworkAdapterError) -> ResponderHandshakeOutput {
        recordNoiseHandshakeAttempt()
        let output = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: mode.noisePattern,
            preSharedKey: preSharedKey,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: deriveMediaSubsession
        )
        try mode.requireSealedKind(in: output.clientPayload)
        return output
    }

    func authenticatePowerActionPeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        guard localProtocolFeatures.contains(.shortNoisePowerAction) else {
            throw .invalidHandshakeHeader
        }
        guard noiseMessage1.count <= HandshakeClientMessage.maxPowerActionNoiseMessage1Bytes else {
            throw .messageTooLarge(
                maxBytes: HandshakeClientMessage.maxPowerActionNoiseMessage1Bytes,
                actual: noiseMessage1.count
            )
        }
        guard activePowerActionCount < maxConcurrentPowerActions else {
            throw .hostBusy
        }
        activePowerActionCount += 1
        defer { activePowerActionCount -= 1 }

        let responderResult = try runArbiterNoiseHandshake(
            mode: .powerAction,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: false
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let expectedRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        try await verifyPowerActionPeerPreConfirm(
            responder: responderResult,
            remoteKey: remoteKey,
            expectedRevocationGeneration: expectedRevocationGeneration,
            routeContext: routeContext,
            on: channel
        )

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await sendHandshake(message2Bytes, on: channel)

        var transport = responderResult.transport
        do throws(NetworkAdapterError) {
            try await completePowerActionExchange(
                transport: &transport,
                remoteKey: remoteKey,
                expectedRevocationGeneration: expectedRevocationGeneration,
                routeContext: routeContext,
                on: channel
            )
        } catch {
            await channel.close()
            throw error
        }
    }

    private func verifyPowerActionPeerPreConfirm(
        responder: ResponderHandshakeOutput,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        do throws(NetworkAdapterError) {
            try await verifyPowerActionAuthorization(
                remoteKey: remoteKey,
                expectedRevocationGeneration: expectedRevocationGeneration,
                routeContext: routeContext,
                responderTransport: responder.transport
            )
        } catch {
            if error == .unauthorizedPeer {
                await sendAuthenticatedPreConfirmRejection(
                    .unauthorizedPeer,
                    responder: responder,
                    expectedClientTag: HandshakeConfirmation.powerActionClientTag,
                    on: channel
                )
            }
            throw error
        }
    }

    private func completePowerActionExchange(
        transport: inout TransportSession,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
        try verifyClientHandshakeConfirmationBytes(
            confirmationBytes,
            expectedTag: HandshakeConfirmation.powerActionClientTag,
            transport: &transport
        )
        try await verifyPowerActionPostConfirm(
            transport: &transport,
            remoteKey: remoteKey,
            expectedRevocationGeneration: expectedRevocationGeneration,
            routeContext: routeContext,
            on: channel
        )

        let readyBytes = try encodeServerHandshakeReady(
            tag: HandshakeConfirmation.powerActionReadyTag,
            transport: &transport
        )
        try await sendHandshake(readyBytes, on: channel)

        let (requestID, action) = try await readAndDecodePowerActionRequest(
            from: channel,
            transport: &transport
        )
        try await verifyPowerActionAuthorization(
            remoteKey: remoteKey,
            expectedRevocationGeneration: expectedRevocationGeneration,
            routeContext: routeContext,
            responderTransport: transport
        )

        let result = await executePowerActionHandler(
            requestID: requestID,
            action: action,
            remoteKey: remoteKey,
            expectedRevocationGeneration: expectedRevocationGeneration,
            routeContext: routeContext
        )
        let replyCiphertext = try encodePowerActionReply(result, transport: &transport)
        await channel.closeWithFinalFrame(replyCiphertext)
    }

    private func verifyPowerActionPostConfirm(
        transport: inout TransportSession,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        try ensureListenerEpochValid(listenerID: routeContext.listenerID, epoch: routeContext.acceptedEpoch)
        guard !isRejectingNewSessionsForUpdate else {
            throw .connectionClosed
        }
        try ensureTailscalePolicyAllows(routeContext)
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(remoteKey)
            guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
                throw .unauthorizedPeer
            }
        } catch {
            if error == .unauthorizedPeer {
                await sendAuthenticatedFinalRejection(.unauthorizedPeer, transport: &transport, on: channel)
            }
            throw error
        }
    }

    private func verifyPowerActionAuthorization(
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        responderTransport: TransportSession?
    ) async throws(NetworkAdapterError) {
        try await requireUnmarkedPeer(remoteKey)
        let peers = try await peerStore.loadPeers()
        let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
        if let responderTransport {
            guard responderTransport.isRemoteStaticAuthorized(in: allowedKeys) else {
                throw .unauthorizedPeer
            }
        } else {
            guard allowedKeys.contains(remoteKey) else {
                throw .unauthorizedPeer
            }
        }
        try ensurePowerActionPeerAllowed(
            remoteKey,
            since: expectedRevocationGeneration,
            routeContext: routeContext
        )
    }

    private func tryPerformPowerCall(
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        performIfAuthorized: @Sendable () -> Bool?
    ) async -> PowerCallOutcome {
        do throws(NetworkAdapterError) {
            try await verifyPowerActionAuthorization(
                remoteKey: remoteKey,
                expectedRevocationGeneration: expectedRevocationGeneration,
                routeContext: routeContext,
                responderTransport: nil
            )
            try ensurePowerActionPeerAllowed(
                remoteKey,
                since: expectedRevocationGeneration,
                routeContext: routeContext
            )
        } catch {
            return .callerUnavailable
        }
        guard let accepted = performIfAuthorized() else {
            return .hostDisarmed
        }
        return accepted ? .accepted : .rejected
    }

    private func ensurePowerActionPeerAllowed(
        _ remoteKey: NoisePublicKey,
        since revocationGeneration: UInt64,
        routeContext: PeerRouteContext
    ) throws(NetworkAdapterError) {
        try ensureListenerEpochValid(listenerID: routeContext.listenerID, epoch: routeContext.acceptedEpoch)
        guard !isRejectingNewSessionsForUpdate else {
            throw .connectionClosed
        }
        try ensureTailscalePolicyAllows(routeContext)
        guard !isPeerRevoked(remoteKey, since: revocationGeneration) else {
            throw .unauthorizedPeer
        }
    }

    private func readAndDecodePowerActionRequest(
        from channel: any HostSessionWireChannel,
        transport: inout TransportSession
    ) async throws(NetworkAdapterError) -> (UUID, PowerActionKind) {
        let ciphertext = try await readBeforeDeadline(on: channel) {
            try await channel.readEncryptedFrame(maxCiphertextBytes: Self.maxPowerActionCiphertextBytes)
        }
        guard ciphertext.count <= Self.maxPowerActionCiphertextBytes else {
            throw .messageTooLarge(maxBytes: Self.maxPowerActionCiphertextBytes, actual: ciphertext.count)
        }
        let plaintext: Data
        do {
            plaintext = try transport.decrypt(ciphertext)
        } catch {
            throw .noise(error)
        }
        guard plaintext.count <= Self.maxPowerActionPlaintextBytes else {
            throw .messageTooLarge(maxBytes: Self.maxPowerActionPlaintextBytes, actual: plaintext.count)
        }
        let frame: WireFrame
        let message: ControlMessage
        do throws(ProtocolError) {
            frame = try WireFrame.decode(plaintext)
            guard frame.channel == .control else {
                throw .invalidState(expected: "control", actual: "\(frame.channel)")
            }
            message = try ControlMessage.decode(frame.payload)
        } catch {
            throw .protocolViolation(error)
        }
        switch message {
        case let .lockMac(requestID):
            return (requestID, .lock)
        case let .sleepMac(requestID):
            return (requestID, .sleep)
        default:
            throw .protocolViolation(.invalidState(expected: "powerAction", actual: "otherControl"))
        }
    }

    private func executePowerActionHandler(
        requestID: UUID,
        action: PowerActionKind,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext
    ) async -> PowerActionResult {
        guard let handler = powerActionHandler else {
            return PowerActionResult(requestID: requestID, action: action, status: .refusedNotReady)
        }
        let request = ShortPowerActionRequest(
            requestID: requestID,
            action: action,
            peerPublicKey: remoteKey,
            transportKind: routeContext.transportKind,
            performIfAuthorized: { [weak self] call in
                guard let self else {
                    return .callerUnavailable
                }
                return await self.tryPerformPowerCall(
                    remoteKey: remoteKey,
                    expectedRevocationGeneration: expectedRevocationGeneration,
                    routeContext: routeContext,
                    performIfAuthorized: call
                )
            }
        )
        let rawResult = await handler(request)
        guard rawResult.requestID == requestID, rawResult.action == action else {
            return PowerActionResult(requestID: requestID, action: action, status: .failed)
        }
        return rawResult
    }

    private func encodePowerActionReply(
        _ result: PowerActionResult,
        transport: inout TransportSession
    ) throws(NetworkAdapterError) -> Data {
        let frameBytes: Data
        do {
            let payload = try ControlMessage.powerActionResult(result).encode()
            frameBytes = try WireFrame(channel: .control, payload: payload).encode()
        } catch {
            throw .protocolViolation(error)
        }
        do {
            return try transport.encrypt(frameBytes)
        } catch {
            throw .noise(error)
        }
    }
}
