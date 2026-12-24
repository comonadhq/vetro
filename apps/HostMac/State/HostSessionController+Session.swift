import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import RateControl

extension HostSessionController {
    func installServerCallbacks(on _: HostQuicServer) async {
        guard let arbiter = sessionArbiter else {
            return
        }
        await arbiter.setManualSASVerifier { [weak self] request in
            guard let self else {
                return false
            }
            return await self.awaitManualSASConfirmation(request)
        }
        await arbiter.setQuickTunnelApprovalVerifier { [weak self] request in
            guard let self else {
                return false
            }
            return await self.awaitQuickTunnelApproval(request)
        }
        await arbiter.setSessionEventHandler { [weak self] event in
            await self?.handleSessionEvent(event)
        }
        await arbiter.setFrameHandler { [weak self] sessionID, action, hostArbiter in
            await self?.handleSessionAction(sessionID: sessionID, action: action, on: hostArbiter)
        }
        await arbiter.setRejectedPreNegotiationCareHandler { [weak self] rejection in
            await self?.recordPreNegotiationCareRefusal(rejection)
        }
        await arbiter.setPowerActionHandler { [weak self] request in
            guard let self else {
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedNotReady)
            }
            return await self.handleShortPowerAction(request)
        }
    }

    func awaitManualSASConfirmation(_ request: ManualSASRequest) async -> Bool {
        defer {
            cancelledManualSASAttempts.remove(request.attemptID)
        }
        guard activePairingOffer?.ticket.ticketID == request.ticketID, !Task.isCancelled else {
            return false
        }
        resolvePendingManualSAS(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledManualSASAttempts.remove(request.attemptID) != nil
                    || Task.isCancelled
                    || activePairingOffer?.ticket.ticketID != request.ticketID {
                    continuation.resume(returning: false)
                    return
                }
                if var offer = activePairingOffer {
                    offer.manualCodeCheck = .awaiting(PendingManualCodePrompt(
                        attemptID: request.attemptID,
                        code: request.shortAuthenticationString
                    ))
                    activePairingOffer = offer
                }
                manualSASWaiter = PendingManualSASWaiter(
                    ticketID: request.ticketID,
                    attemptID: request.attemptID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelManualSAS(attemptID: request.attemptID)
            }
        }
    }

    func cancelManualSAS(attemptID: UUID) {
        if let waiter = manualSASWaiter, waiter.attemptID == attemptID {
            resolvePendingManualSAS(false)
        } else {
            cancelledManualSASAttempts.insert(attemptID)
        }
    }

    func resolvePendingManualSAS(_ approved: Bool) {
        if let waiter = manualSASWaiter {
            manualSASWaiter = nil
            if var offer = activePairingOffer, offer.ticket.ticketID == waiter.ticketID {
                offer.manualCodeCheck = approved ? .approved(attemptID: waiter.attemptID) : .denied
                activePairingOffer = offer
            }
            waiter.continuation.resume(returning: approved)
        } else if var offer = activePairingOffer, offer.pendingManualCode != nil {
            offer.manualCodeCheck = .notAsked
            activePairingOffer = offer
        }
    }

    func handleSessionEvent(_ event: HostSessionEvent) async {
        switch event {
        case let .connected(session):
            await handleConnectedSession(session)
        case let .disconnected(sessionID, _, _):
            disarmSessionSubsystems(forSession: sessionID)
            let wasActive = activeSessionID == sessionID
            let wasQuickTunnel = wasActive && activeTransportKind == .cloudflareQuickTunnel
            let revokedGrant: DetachedFileWriteGrant?
            if wasActive {
                stopTunnelCongestionSampler()
                revokedGrant = clearActiveSessionState()
            } else {
                revokedGrant = nil
            }
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
            if wasQuickTunnel {
                await recordQuickTunnelSessionActivity()
            }
        }
    }

    private func handleConnectedSession(_ session: AuthenticatedPeerSession) async {
        guard isHosting else {
            await virtualDisplayManager.invalidateOwner(session.sessionID)
            await captureCoordinator.stop(ownerID: session.sessionID)
            return
        }
        let (previousSessionID, previousGrant) = activateIncomingSessionState(session)
        if let previousSessionID, previousSessionID != session.sessionID {
            releaseSessionHold(for: previousSessionID)
            endSignInApproval(of: previousSessionID)
            await retireSessionSurface(previousSessionID, releaseInputReason: nil, revokedGrant: previousGrant)
        }
        guard isHosting, activeSessionID == session.sessionID else {
            await virtualDisplayManager.invalidateOwner(session.sessionID)
            return
        }
        if session.transportKind == .cloudflareQuickTunnel {
            await recordQuickTunnelSessionActivity()
            guard isHosting, activeSessionID == session.sessionID else {
                await virtualDisplayManager.invalidateOwner(session.sessionID)
                return
            }
        }
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self, self.isHosting, self.activeSessionID == session.sessionID else { return }
            await self.inputEngine.activateSession(session.sessionID, inputEnabled: false)
        }
        guard isHosting, activeSessionID == session.sessionID else {
            await virtualDisplayManager.invalidateOwner(session.sessionID)
            return
        }
        let latestPeers = await (try? peerStore.loadPeers()) ?? []
        guard isHosting, activeSessionID == session.sessionID else {
            await virtualDisplayManager.invalidateOwner(session.sessionID)
            return
        }
        let tailnetJoin = newTailnetJoin(
            previous: pairedPeers,
            current: latestPeers,
            peerPublicKeyHex: session.peerPublicKey.hexString
        )
        pairedPeers = latestPeers
        activePeerName = latestPeers.first { $0.publicKeyHex == session.peerPublicKey.hexString }?.name ?? session
            .peerID
        isSharingBadgeVisible = true
        notifyBadgeObserver()
        startTunnelCongestionSamplerIfNeeded(for: session.sessionID, transportKind: session.transportKind)
        if let tailnetJoin {
            await noteTailnetJoin(of: tailnetJoin)
        }
    }

    func handleSessionAction(sessionID: UUID, action: SessionAction, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if !activeSessionWelcomeSent {
            switch action {
            case .acceptControl(.hello), .acceptControl(.ping), .acceptControl(.pong), .terminate:
                break
            case .acceptControl, .acceptInput, .acceptMedia:
                return
            }
        }
        switch action {
        case let .acceptInput(surfaceInput):
            await handleAcceptedSurfaceInput(surfaceInput, sessionID: sessionID, on: host)
        case let .acceptControl(message):
            await handleControlMessage(message, sessionID: sessionID, on: host)
        case let .acceptMedia(mediaAction):
            if case let .acceptBulk(bulkFrame) = mediaAction {
                await handleIncomingBulkFrame(bulkFrame, sessionID: sessionID, on: host)
            }
        case .terminate:
            guard activeSessionID == sessionID else {
                return
            }
            stopTunnelCongestionSampler()
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
    }

    func dispatchSurfaceInput(
        _ surfaceInput: SurfaceInput,
        sessionID: UUID,
        phase: SessionPhase,
        on host: HostSessionArbiter
    ) async {
        do {
            try await inputEngine.handleSurfaceInput(surfaceInput, sessionID: sessionID, sessionPhase: phase)
        } catch InputEngineError.accessibilityPermissionMissing {
            await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
        } catch InputEngineError.surfaceGeometryChanged {
            await handleFocusedWindowGeometryInvalidated(sessionID: sessionID, on: host)
        } catch InputEngineError.protocolViolation(.inputDisabledByHost),
            InputEngineError.sessionInactive,
            InputEngineError.surfaceUnavailable,
            InputEngineError.staleSurfaceToken,
            InputEngineError.pointerOutsideSurface,
            InputEngineError.surfaceOccluded,
            InputEngineError.focusedApplicationNotFrontmost,
            InputEngineError.screenLocked,
            InputEngineError.secureEventInputActive {
            return
        } catch {
            lastError = HostErrorNotice(area: .session, message: "\(error)")
        }
    }

    func handleControlMessage(_ message: ControlMessage, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if await handleDelegatedControlMessage(message, sessionID: sessionID, on: host) {
            return
        }
        switch message {
        case let .hello(hello):
            await handleHello(hello, sessionID: sessionID, on: host)
        case .requestKeyframe:
            await captureCoordinator.requestKeyframe(ownerID: sessionID)
        case let .ping(timestampMs):
            await sendControl(.pong(timestampMs: timestampMs), sessionID: sessionID, on: host)
        case let .clientSignInRequest(url):
            receiveSignInRequest(url: url, sessionID: sessionID)
        case let .clientActivity(activity):
            await handleClientActivity(activity, sessionID: sessionID, on: host)
        case let .setAudioEnabled(enabled):
            await handleSetAudioEnabled(enabled, sessionID: sessionID, on: host)
        case let .setClipboardSync(enabled, generation):
            handleSetClipboardSync(enabled, generation: generation, sessionID: sessionID, on: host)
        case let .clipboardPush(requestID, text):
            await handleClipboardPush(requestID: requestID, text: text, sessionID: sessionID, on: host)
        case .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .pong, .clipboardFromHost,
             .revokeSession, .configureVirtualDisplay, .displaysUpdated, .listWindows,
             .windowList, .surfaceChanged, .requestSurfaceSync, .audioState, .fileTransfer,
             .clipboardPushResult, .frontmostApp, .lockMac, .sleepMac, .powerActionResult,
             .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult:
            break
        }
    }

    private func handleDelegatedControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        if await handleSurfaceControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handlePowerAndResourceControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleCareControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        if await handleBiometricUnlockControlMessage(message, sessionID: sessionID, on: host) {
            return true
        }
        return await handleHostUpdateControlMessage(message, sessionID: sessionID, on: host)
    }

    private func handleSurfaceControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .selectDisplay(requestID, displayID):
            await handleSelectDisplay(requestID: requestID, displayID: displayID, sessionID: sessionID, on: host)
            return true
        case let .configureVirtualDisplay(requestID, request):
            await handleConfigureVirtualDisplay(
                requestID: requestID,
                request: request,
                sessionID: sessionID,
                on: host
            )
            return true
        case let .listWindows(requestID):
            await handleListWindows(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .focusWindow(requestID, identity):
            await handleFocusWindow(requestID: requestID, identity: identity, sessionID: sessionID, on: host)
            return true
        case let .requestSurfaceSync(requestID):
            await handleRequestSurfaceSync(requestID: requestID, sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func activeNegotiatedFeatures() async -> ProtocolFeatureSet? {
        guard let sessionID = activeSessionID, let sessionArbiter else {
            return nil
        }
        return await sessionArbiter.negotiatedFeatures(for: sessionID)
    }

    func handleHello(
        _ hello: HelloPayload,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        activePeerName = hello.deviceName
        guard await prepareAccessibilityForHello(sessionID: sessionID) else {
            return
        }
        let displays = await listAdvertisedDisplays(for: sessionID) ?? []
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let welcomeGate = WelcomeFrameGate()
        let initialOutcome = await startInitialSurfaceForSession(
            sessionID: sessionID,
            codec: hello.supportsHEVC ? .hevc : .h264,
            welcomeGate: welcomeGate
        )
        guard await prepareAccessibilityForHello(sessionID: sessionID) else {
            return
        }
        var syncResult = SessionInputSyncResult(inputEnabled: nil, revokedSessionID: nil, revokedGrant: nil)
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self, self.isHosting else {
                return
            }
            syncResult = await self.syncStableSessionInputState(for: sessionID, on: host)
        }
        await finishInlineRevokedTransfer(from: syncResult, notifyClient: false)
        guard syncResult.inputEnabled != nil, isHosting, activeSessionID == sessionID,
              let welcomeInputEnabled = await sendAuthorizedWelcomeAndSurface(
                  displays: displays,
                  initialOutcome: initialOutcome,
                  sessionID: sessionID,
                  on: host
              ), isHosting, activeSessionID == sessionID else {
            return
        }
        surfaceState.lastAdvertisedInputEnabled = welcomeInputEnabled
        activeSessionWelcomeSent = true
        acquireSessionHold(for: sessionID)
        await finalizeHelloAuthorityAndInputPolicy(sessionID: sessionID, welcomeGate: welcomeGate, on: host)
        await sendHostWakeInfoIfNegotiated(sessionID: sessionID, on: host)
        await sendInitialHostLockStateIfNegotiated(sessionID: sessionID, on: host)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
    }

    private func activateIncomingSessionState(
        _ session: AuthenticatedPeerSession
    ) -> (previousSessionID: UUID?, previousGrant: DetachedFileWriteGrant) {
        let previousSessionID = activeSessionID
        if let previousSessionID, previousSessionID != session.sessionID {
            disarmSessionSubsystems(forSession: previousSessionID)
        }
        recheckGestureShortcuts()
        stopTunnelCongestionSampler()
        let previousGrant = detachAndBeginRevokingFileWriteGrant()
        activeSessionID = session.sessionID
        activeTransportKind = session.transportKind
        activeSessionWelcomeSent = false
        surfaceState.resetForNewSession()
        activePeerPublicKey = session.peerPublicKey
        activeShortAuthenticationString = session.shortAuthenticationString
        if activePairingOffer != nil {
            activePairingOffer = nil
            sessionClearedPairingOfferCount &+= 1
        }
        return (previousSessionID, previousGrant)
    }

    func handleWelcomeFailure(_ error: Error, for sessionID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        releaseSessionHold(for: sessionID)
        surfaceState.resetForNewSession()
        isCaptureActive = false
        activeSessionWelcomeSent = false
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self, self.activeSessionID == sessionID else {
                return
            }
            await self.syncSessionInputState(false, for: sessionID, on: host)
        }
        await captureCoordinator.stop(ownerID: sessionID)
        if activeSessionID == sessionID {
            lastError = HostErrorNotice(area: .session, message: "\(error)")
        }
    }

    var activeCaptureProfile: TransportProfile {
        switch activeTransportKind {
        case .localNetwork:
            .localNetwork
        case .tailscaleDirect:
            .tailnet
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            .cloudflareTunnel
        }
    }

    @discardableResult
    func clearActiveSessionState() -> DetachedFileWriteGrant {
        releaseAllSessionHolds()
        disarmSessionSubsystems()
        let revokedGrant = detachAndBeginRevokingFileWriteGrant()
        isSharingBadgeVisible = false
        isCaptureActive = false
        endSignInApproval(of: activeSessionID)
        activeSessionID = nil
        activeTransportKind = .localNetwork
        activeSessionWelcomeSent = false
        surfaceState.resetForNewSession()
        activePeerPublicKey = nil
        activePeerName = nil
        activeShortAuthenticationString = nil
        notifyBadgeObserver()
        return revokedGrant
    }

    func setSharingBadgeObserver(_ observer: ((Bool, Bool) -> Void)?) {
        onSharingBadgeChange = observer
        observer?(isSharingBadgeVisible, isViewOnly)
    }

    func notifyBadgeObserver() {
        onSharingBadgeChange?(isSharingBadgeVisible, isViewOnly)
    }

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

    func revokePeer(_ peer: PairedPeer) async throws {
        let publicKey: NoisePublicKey
        do {
            publicKey = try peer.noisePublicKey()
        } catch {
            throw NetworkAdapterError.noise(error)
        }
        await eraseRemoteUnlockOnPeerRevocation(revokedPeerName: peer.name, revokedPeerPublicKey: publicKey)
        if activePeerPublicKey == publicKey {
            disarmSessionSubsystems()
            let revokedSessionID = activeSessionID
            stopTunnelCongestionSampler()
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(revokedSessionID, releaseInputReason: .revocation, revokedGrant: revokedGrant)
        }
        if let activeServer = server {
            try await activeServer.revokePeer(publicKey: publicKey)
        } else {
            try await revokeMarkStore.saveMark(for: publicKey)
            try await peerStore.revokePeer(publicKey: publicKey)
            try await revokeMarkStore.clearMark(for: publicKey)
        }
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
        await reconcileSharing()
    }
}
