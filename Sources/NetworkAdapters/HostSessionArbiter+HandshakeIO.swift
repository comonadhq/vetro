import CryptoNoise
import Foundation

private extension HostSessionWireChannel {
    func makeClosingLifetime() -> CompositeSocketLifetime {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(
            abort: { Task { await self.close() } },
            waitForClosure: { await self.close() }
        )
        return lifetime
    }
}

extension HostSessionArbiter {
    func sendHandshake(_ bytes: Data, on channel: any HostSessionWireChannel) async throws(NetworkAdapterError) {
        try await sendBeforeDeadline(on: channel) {
            try await channel.sendHandshakeBytes(bytes)
        }
    }

    func sendReady(_ bytes: Data, on channel: any HostSessionWireChannel) async throws(NetworkAdapterError) {
        let deliver = readyDeliverySender
        try await sendBeforeDeadline(on: channel) {
            try await deliver(channel, bytes)
        }
    }

    func sendUnverifiedRejection(of error: NetworkAdapterError, on channel: any HostSessionWireChannel) async {
        guard error != .connectionClosed,
              let bytes = try? HandshakeServerResponse.rejected(error.rejectionCode).encode()
        else {
            return
        }
        try? await sendHandshake(bytes, on: channel)
    }

    func readBoundedHandshakeConfirmation(
        from channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> Data {
        let confirmation = try await readBeforeDeadline(on: channel) {
            try await channel.readHandshakeConfirmation()
        }
        guard confirmation.count <= HandshakeConfirmation.maxConfirmationCiphertextBytes else {
            throw .messageTooLarge(
                maxBytes: HandshakeConfirmation.maxConfirmationCiphertextBytes,
                actual: confirmation.count
            )
        }
        return confirmation
    }

    func readBeforeDeadline(
        on channel: any HostSessionWireChannel,
        read: @escaping @Sendable () async throws -> Data
    ) async throws(NetworkAdapterError) -> Data {
        try await withSocketDeadline(
            deadlineFromNow(seconds: handshakeTimeoutSeconds),
            lifetime: channel.makeClosingLifetime(),
            operation: read
        )
    }

    func sendAuthenticatedPreConfirmRejection(
        _ code: HandshakeRejectionCode,
        responder: ResponderHandshakeOutput,
        expectedClientTag: Data = HandshakeConfirmation.clientTag,
        spending ticket: PairingTicket? = nil,
        on channel: any HostSessionWireChannel
    ) async {
        guard let message2Bytes = try? HandshakeServerResponse.accepted(noiseMessage2: responder.message2).encode()
        else {
            await channel.close()
            return
        }
        do {
            try await sendHandshake(message2Bytes, on: channel)
            var transport = responder.transport
            let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
            try verifyClientHandshakeConfirmationBytes(
                confirmationBytes,
                expectedTag: expectedClientTag,
                transport: &transport
            )
            if let ticket {
                try await spend(ticket, transport: &transport, on: channel)
                await sessionEventHandler?(.pairingFailed(offerID: ticket.offerID))
            }
            await sendAuthenticatedFinalRejection(code, transport: &transport, on: channel)
        } catch {
            await channel.close()
        }
    }

    func confirmPairing(
        _ ticket: PairingTicket,
        with responder: ResponderHandshakeOutput,
        over routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> TransportSession {
        guard ticket.mode.requiresManualSASConfirmation || routeContext.requiresQuickTunnelApproval else {
            return try await sendMessage2AndConfirm(responder: responder, spending: ticket, on: channel)
        }
        guard pairingRegistry.takeDigitAnswer(for: ticket) else {
            await endAfterLastDigitAnswer(ticket)
            throw .pairingNotActive
        }
        do throws(NetworkAdapterError) {
            return try await sendMessage2AndConfirm(responder: responder, spending: ticket, on: channel)
        } catch {
            await endAfterLastDigitAnswer(ticket)
            throw error
        }
    }

    private func endAfterLastDigitAnswer(_ ticket: PairingTicket) async {
        if pairingRegistry.endAfterLastDigitAnswer(ticket) {
            await sessionEventHandler?(.pairingFailed(offerID: ticket.offerID))
        }
    }

    func spend(
        _ ticket: PairingTicket,
        transport: inout TransportSession,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        do throws(NetworkAdapterError) {
            _ = try await pairingRegistry.consume(ticketID: ticket.ticketID, nowUnixSeconds: clock())
        } catch {
            await sendAuthenticatedFinalRejection(error.rejectionCode, transport: &transport, on: channel)
            throw error
        }
        await sessionEventHandler?(.pairingStarted(offerID: ticket.offerID))
    }

    func sendAuthenticatedFinalRejection(
        _ code: HandshakeRejectionCode,
        transport: inout TransportSession,
        on channel: any HostSessionWireChannel
    ) async {
        if let bytes = try? encodeServerAuthenticatedRejection(code, transport: &transport) {
            try? await sendHandshake(bytes, on: channel)
        }
        await channel.close()
    }

    private func sendBeforeDeadline(
        on channel: any HostSessionWireChannel,
        send: @escaping @Sendable () async throws -> Void
    ) async throws(NetworkAdapterError) {
        try await sendWithSocketDeadline(
            deadlineFromNow(seconds: handshakeTimeoutSeconds),
            lifetime: channel.makeClosingLifetime(),
            send: send
        )
    }
}
