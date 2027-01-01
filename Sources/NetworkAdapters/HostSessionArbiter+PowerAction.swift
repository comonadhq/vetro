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

struct ShortExchange {
    let mode: ShortRequestMode
    let route: PeerRouteContext
    let remoteKey: NoisePublicKey
    let revocationGeneration: UInt64
    var transport: TransportSession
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
        over transportKind: PeerTransportKind,
        preSharedKey: NoisePreSharedKey? = nil,
        noiseMessage1: Data,
        deriveMediaSubsession: Bool = false
    ) throws(NetworkAdapterError) -> ResponderHandshakeOutput {
        recordNoiseHandshakeAttempt()
        let output = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            prologue: transportKind.noisePrologue,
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
        try await answerShortRequest(
            .power,
            places: maxConcurrentPowerActions,
            noiseMessage1: noiseMessage1,
            routeContext: routeContext,
            on: channel
        )
    }

    func answerShortRequest(
        _ mode: ShortRequestMode,
        places: Int,
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        var exchange = try await openShortExchange(
            mode,
            noiseMessage1: noiseMessage1,
            routeContext: routeContext,
            on: channel
        )
        do throws(NetworkAdapterError) {
            try await completeShortExchange(&exchange, places: places, on: channel)
        } catch {
            await channel.close()
            throw error
        }
    }

    func openShortExchange(
        _ mode: ShortRequestMode,
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> ShortExchange {
        guard noiseMessage1.count <= mode.maxNoiseMessage1Bytes else {
            throw .messageTooLarge(maxBytes: mode.maxNoiseMessage1Bytes, actual: noiseMessage1.count)
        }
        let responderResult = try runArbiterNoiseHandshake(
            mode: mode.wireMode,
            over: routeContext.transportKind,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: false
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        var exchange = ShortExchange(
            mode: mode,
            route: routeContext,
            remoteKey: remoteKey,
            revocationGeneration: revocationGenerations[remoteKey] ?? 0,
            transport: responderResult.transport
        )
        try await verifyShortPeerPreConfirm(exchange, responder: responderResult, on: channel)

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await sendHandshake(message2Bytes, on: channel)
        do throws(NetworkAdapterError) {
            let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
            try verifyClientHandshakeConfirmationBytes(
                confirmationBytes,
                expectedTag: mode.clientTag,
                transport: &exchange.transport
            )
            try await verifyPeerPostConfirm(
                transport: &exchange.transport,
                remoteKey: remoteKey,
                expectedRevocationGeneration: exchange.revocationGeneration,
                routeContext: routeContext,
                on: channel
            )
        } catch {
            await channel.close()
            throw error
        }
        return exchange
    }

    private func verifyShortPeerPreConfirm(
        _ exchange: ShortExchange,
        responder: ResponderHandshakeOutput,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        do throws(NetworkAdapterError) {
            try await verifyPowerActionAuthorization(
                remoteKey: exchange.remoteKey,
                expectedRevocationGeneration: exchange.revocationGeneration,
                routeContext: exchange.route,
                responderTransport: responder.transport
            )
        } catch {
            if error.isDecisionOfTheHost {
                await sendAuthenticatedPreConfirmRejection(
                    error.rejectionCode,
                    responder: responder,
                    expectedClientTag: exchange.mode.clientTag,
                    on: channel
                )
            }
            throw error
        }
    }

    private func completeShortExchange(
        _ exchange: inout ShortExchange,
        places: Int,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        let mode = exchange.mode
        guard openShortRequests[mode, default: 0] < places else {
            await sendAuthenticatedFinalRejection(.hostBusy, transport: &exchange.transport, on: channel)
            throw .hostBusy
        }
        openShortRequests[mode, default: 0] += 1
        defer { openShortRequests[mode, default: 0] -= 1 }

        let readyBytes = try encodeServerHandshakeReady(tag: mode.readyTag, transport: &exchange.transport)
        try await sendHandshake(readyBytes, on: channel)

        let request = try await readShortRequest(mode, from: channel, transport: &exchange.transport)
        try await verifyStillAuthorized(exchange)
        let reply = await makeReply(
            to: request,
            remoteKey: exchange.remoteKey,
            expectedRevocationGeneration: exchange.revocationGeneration,
            routeContext: exchange.route
        )
        if mode == .status {
            try await verifyStillAuthorized(exchange)
        }
        let replyCiphertext = try encodeShortReply(reply, transport: &exchange.transport)
        await channel.closeWithFinalFrame(replyCiphertext)
    }

    private func verifyStillAuthorized(_ exchange: ShortExchange) async throws(NetworkAdapterError) {
        try await verifyPowerActionAuthorization(
            remoteKey: exchange.remoteKey,
            expectedRevocationGeneration: exchange.revocationGeneration,
            routeContext: exchange.route,
            responderTransport: exchange.transport
        )
    }

    private func makeReply(
        to request: ShortRequest,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext
    ) async -> ControlMessage {
        switch request {
        case let .power(requestID, action):
            await .powerActionResult(executePowerActionHandler(
                requestID: requestID,
                action: action,
                remoteKey: remoteKey,
                expectedRevocationGeneration: expectedRevocationGeneration,
                routeContext: routeContext
            ))
        case let .status(requestID):
            await .hostStatus(readStatus(requestID: requestID))
        }
    }

    func verifyPeerPostConfirm(
        transport: inout TransportSession,
        remoteKey: NoisePublicKey,
        expectedRevocationGeneration: UInt64,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(remoteKey)
            try ensurePeerStillAllowed(
                remoteKey,
                since: expectedRevocationGeneration,
                routeContext: routeContext
            )
        } catch {
            if error.isDecisionOfTheHost {
                await sendAuthenticatedFinalRejection(error.rejectionCode, transport: &transport, on: channel)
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
        try ensurePeerStillAllowed(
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
            try ensurePeerStillAllowed(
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

    func ensurePeerStillAllowed(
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

    private func readShortRequest(
        _ mode: ShortRequestMode,
        from channel: any HostSessionWireChannel,
        transport: inout TransportSession
    ) async throws(NetworkAdapterError) -> ShortRequest {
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
        guard let request = ShortRequest(message), request.mode == mode else {
            throw .protocolViolation(.invalidState(expected: "shortRequest", actual: "otherControl"))
        }
        return request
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

    private func encodeShortReply(
        _ reply: ControlMessage,
        transport: inout TransportSession
    ) throws(NetworkAdapterError) -> Data {
        let frameBytes: Data
        do {
            let payload = try reply.encode()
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
