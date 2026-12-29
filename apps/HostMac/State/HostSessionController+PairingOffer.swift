import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

private struct PairingOfferBuildContext {
    let ticket: PairingTicket
    let mode: PairingChannelMode
    let publicKey: NoisePublicKey
    let routes: [TransportRoute]
    let advert: TailnetAdvert?
    let primaryAddress: String
    let port: UInt16
}

extension HostSessionController {
    private static let longestSessionEnd = Duration.seconds(5)

    func approveManualSAS(attemptID: UUID) {
        guard let waiter = manualSASWaiter, waiter.attemptID == attemptID else {
            return
        }
        resolvePendingManualSAS(waiter.ticketID == activePairingOffer?.ticket.ticketID)
    }

    func denyManualSAS(attemptID: UUID) {
        guard manualSASWaiter?.attemptID == attemptID else {
            return
        }
        resolvePendingManualSAS(false)
    }

    @discardableResult
    func beginPairing(
        mode: PairingChannelMode,
        advertisedHost: String? = nil
    ) async throws -> ActivePairingOffer {
        try await issueActivePairingOffer(mode: mode, advertisedHost: advertisedHost)
    }

    func dismissPairingOffer() {
        pairingOfferEpoch &+= 1
        activePairingOffer = nil
        hasPairedNewDevice = false
        resolvePendingManualSAS(false)
        if quickTunnelApprovalWaiter != nil {
            resolvePendingQuickTunnelApproval(false)
        }
        pairingRegistry.invalidateActiveTicketsImmediately()
        guard let arbiter = sessionArbiter else {
            return
        }
        let previous = pendingPairingInvalidationTask
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await arbiter.endPairing()
            if self?.pendingPairingInvalidationToken == token {
                self?.pendingPairingInvalidationTask = nil
                self?.pendingPairingInvalidationToken = nil
            }
        }
        pendingPairingInvalidationToken = token
        pendingPairingInvalidationTask = task
    }

    func pairAnotherDevice() {
        dismissPairingOffer()
        pairingOfferRenewalCount &+= 1
    }

    func endSessionToPair() async {
        await endConnection(ofSession: activeSessionID, reason: .sessionPreempted, until: .now + Self.longestSessionEnd)
    }

    func finishPairingOffer(after session: AuthenticatedPeerSession) {
        if session.wasNewlyPaired {
            sharing.settings.setReturnsToPairDevice(false)
        }
        let showsTheEnd = activePairingOffer != nil || sharing.setupWork.contains(.pairing)
        let hasPaired = hasPairedNewDevice || session.wasNewlyPaired && showsTheEnd
        dismissPairingOffer()
        hasPairedNewDevice = hasPaired
    }

    func markPairingOfferUsed(_ offerID: UUID) {
        if activePairingOffer?.ticket.offerID == offerID {
            activePairingOffer?.isUsed = true
        }
    }

    func replaceUsedPairingOffer(_ offerID: UUID) {
        guard activePairingOffer?.ticket.offerID == offerID else {
            return
        }
        activePairingOffer = nil
        pairingOfferRenewalCount &+= 1
    }

    func endPairing() async {
        dismissPairingOffer()
        await pendingPairingInvalidationTask?.value
    }

    func endPairingOnArbiter() async {
        await pendingPairingInvalidationTask?.value
        await sessionArbiter?.endPairing()
    }

    func issueActivePairingOffer(
        mode: PairingChannelMode,
        advertisedHost: String?
    ) async throws -> ActivePairingOffer {
        guard isHosting, let port = listeningPort, let activeServer = server, let publicKey = hostPublicKey else {
            throw NetworkAdapterError.connectionClosed
        }
        guard activeSessionID == nil else {
            throw NetworkAdapterError.hostBusy
        }
        let startEpoch = hostingEpoch
        pairingOfferEpoch &+= 1
        let startPairingEpoch = pairingOfferEpoch
        activePairingOffer = nil
        resolvePendingManualSAS(false)
        if quickTunnelApprovalWaiter != nil {
            resolvePendingQuickTunnelApproval(false)
        }
        pairingRegistry.invalidateActiveTicketsImmediately()
        await pendingPairingInvalidationTask?.value
        guard isHosting, hostingEpoch == startEpoch, pairingOfferEpoch == startPairingEpoch else {
            throw NetworkAdapterError.connectionClosed
        }
        await sessionArbiter?.endPairing()
        guard isHosting, hostingEpoch == startEpoch, pairingOfferEpoch == startPairingEpoch else {
            throw NetworkAdapterError.connectionClosed
        }
        if advertisedHost == nil, tailscaleRoute == nil {
            await refreshTailscaleRoute(expectedEpoch: startEpoch)
            guard isHosting, hostingEpoch == startEpoch, pairingOfferEpoch == startPairingEpoch else {
                throw NetworkAdapterError.connectionClosed
            }
        }
        let routes = try buildPairingRoutes(advertisedHost: advertisedHost, port: port)
        let advert = tailnetAdvert
        guard let primaryAddress = manualAddress(from: routes, fallback: advertisedHost) else {
            throw TransportError.noAvailableRoutes
        }
        let ticket = await activeServer.beginPairing(mode: mode)
        await pairingRegistry.purgeExpired(nowUnixSeconds: clock())
        guard isHosting, hostingEpoch == startEpoch, pairingOfferEpoch == startPairingEpoch else {
            await sessionArbiter?.invalidatePairingOffer(offerID: ticket.offerID)
            throw NetworkAdapterError.connectionClosed
        }
        let context = PairingOfferBuildContext(
            ticket: ticket,
            mode: mode,
            publicKey: publicKey,
            routes: routes,
            advert: advert,
            primaryAddress: primaryAddress,
            port: port
        )
        let offer = try makeActivePairingOffer(context)
        activePairingOffer = offer
        return offer
    }

    private func makeActivePairingOffer(_ context: PairingOfferBuildContext) throws -> ActivePairingOffer {
        let wakeMACStrings = localProtocolFeatures.contains(.wakeOnLAN)
            ? resolvedWakeMACAddresses().map(\.canonicalString)
            : []
        let payload = try PairingPayload(
            hostPublicKey: context.publicKey,
            preSharedKey: context.ticket.preSharedKey,
            expiresAtUnixSeconds: context.ticket.expiresAtUnixSeconds,
            endpoints: context.routes.map(\.canonicalString),
            hostName: hostDisplayName,
            stableNodeID: context.advert?.stableNodeID.rawValue,
            signerLoginName: context.advert?.signerLoginName,
            wakeMACAddresses: wakeMACStrings
        )
        return ActivePairingOffer(
            ticket: context.ticket,
            mode: context.mode,
            qrURI: payload.encodeURI(),
            advertisedRoutes: context.routes,
            tailnetAdvert: context.advert,
            manualHostAddress: context.primaryAddress,
            manualPort: context.port,
            manualPublicKey: context.publicKey.base64URLString,
            manualPreSharedKey: context.ticket.preSharedKey.base64URLString,
            manualCodeCheck: .notAsked,
            isUsed: false
        )
    }
}
