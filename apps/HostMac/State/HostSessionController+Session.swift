import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import RateControl

extension HostSessionController {
    func installServerCallbacks(on activeServer: HostQuicServer) async {
        guard let arbiter = sessionArbiter else {
            return
        }
        let epoch = hostingEpoch
        await activeServer.setLocalNetworkHandler { [weak self] news in
            Task { @MainActor in self?.noteLocalNetwork(news, epoch: epoch) }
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
        await captureCoordinator.setSurfaceEndHandler { [weak arbiter] sessionID, revision in
            await arbiter?.endSurface(revision, forSession: sessionID)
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
        await arbiter.setStatusHandler { [weak self] in
            await self?.readHostStatus()
        }
        #if VETRO_WORD_LINE
            await arbiter.setWordLineHandler { [weak self] open in
                await self?.takeWords(from: open)
            }
        #endif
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
            if session.wasNewlyPaired {
                Task { await reconcileSharing() }
            }
        case let .pairingStarted(offerID):
            markPairingOfferUsed(offerID)
        case let .pairingFailed(offerID):
            replaceUsedPairingOffer(offerID)
        case let .phoneWentSilent(sessionID):
            await letGo(of: sessionID)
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
        guard !refusesNewSessions else {
            if session.wasNewlyPaired {
                finishPairingOffer(after: session)
            }
            await sessionArbiter?.endActiveSession(sessionID: session.sessionID, reason: .hostSleeping)
            await virtualDisplayManager.invalidateOwner(session.sessionID)
            return
        }
        let (previousSessionID, previousGrant) = activateIncomingSessionState(session)
        if let previousSessionID, previousSessionID != session.sessionID {
            releaseSessionHold(for: previousSessionID)
            endSignInApproval(of: previousSessionID)
            endBiometricReconfirm(of: previousSessionID)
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
        let latestPeers = await (try? peerStore.loadPeers()) ?? pairedPeers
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
            switch mediaAction {
            case let .acceptBulk(bulkFrame): await handleIncomingBulkFrame(bulkFrame, sessionID: sessionID, on: host)
            case let .acceptAudio(packet): receivePhoneVoice(packet, sessionID: sessionID, on: host)
            case .acceptVideo: break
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
            if !surfaceInput.event.isOnlyAMove {
                await captureCoordinator.advanceFrameFence()
            }
        } catch {
            await recover(from: error, sessionID: sessionID, on: host)
            await tellThePhoneOfALift(sessionID: sessionID, on: host)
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
            sendNewest(.pong(timestampMs: timestampMs), of: \.pongs, sessionID: sessionID, on: host)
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
             .submitUnlockApproval, .unlockResult, .passwordFill, .biometricReconfirm, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult, .setMacCursorShown,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .macPrompt, .leaveField, .device:
            break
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
        let features = await host.negotiatedFeatures(for: sessionID)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        await showMacCursor(features?.contains(.macCursorChoice) != true)
        let welcomeGate = WelcomeFrameGate()
        let start = startFirstPicture(
            sessionID: sessionID,
            codec: hello.supportsHEVC ? .hevc : .h264,
            welcomeGate: welcomeGate
        )
        let first = await firstPicture(from: start, sessionID: sessionID)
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
                  displays: first?.displays ?? [],
                  initialOutcome: first?.outcome,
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
        await publishMacPromptIfChanged(sessionID: sessionID, on: host)
        await sendInitialPasswordFillStateIfNegotiated(sessionID: sessionID, on: host)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        await followNewAddresses(sessionID: sessionID, on: host)
        finishFirstPicture(first, from: start, sessionID: sessionID, on: host)
        await watchInputBlock(sessionID: sessionID, on: host)
        await runDeferredDisplayCheckIfNeeded()
    }

    private func activateIncomingSessionState(
        _ session: AuthenticatedPeerSession
    ) -> (previousSessionID: UUID?, previousGrant: DetachedFileWriteGrant) {
        pauseSessionEndTimer()
        keepSessionEnd()
        let previousSessionID = activeSessionID
        endBlackScreens()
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
        finishPairingOffer(after: session)
        return (previousSessionID, previousGrant)
    }

    func handleWelcomeFailure(_ error: Error, for sessionID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        releaseSessionHold(for: sessionID)
        keepSessionEnd()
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
            lastError = HostErrorNotice(
                area: .session,
                message: "This Mac could not show its screen. Choose a display on the phone.",
                cause: error
            )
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
        keepSessionEnd()
        endBlackScreens()
        releaseAllSessionHolds()
        disarmSessionSubsystems()
        let revokedGrant = detachAndBeginRevokingFileWriteGrant()
        isSharingBadgeVisible = false
        isCaptureActive = false
        forgetPointerNotice()
        cancelVirtualKeyboardPreparation()
        endSignInApproval(of: activeSessionID)
        endBiometricReconfirm(of: activeSessionID)
        activeSessionID = nil
        answers = SessionAnswers()
        activeTransportKind = .localNetwork
        activeSessionWelcomeSent = false
        surfaceState.resetForNewSession()
        activePeerPublicKey = nil
        activePeerName = nil
        activeShortAuthenticationString = nil
        notifyBadgeObserver()
        startSessionEndTimer()
        return revokedGrant
    }

    func revokePeer(_ peer: PairedPeer) async throws {
        let publicKey: NoisePublicKey
        do {
            publicKey = try peer.noisePublicKey()
        } catch {
            throw NetworkAdapterError.noise(error)
        }
        clearError(in: .devices)
        alerts.waiting = nil
        let endedSession = activePeerPublicKey == publicKey ? endSessionOfRemovedPeer() : nil
        let removal = Task.immediate { @MainActor in try await removeAccess(of: publicKey) }
        let erase = Task.immediate {
            await eraseRemoteUnlockOnPeerRevocation(revokedPeerName: peer.name, revokedPeerPublicKey: publicKey)
        }
        if let endedSession {
            await retireSessionSurface(
                endedSession.sessionID,
                releaseInputReason: .revocation,
                revokedGrant: endedSession.grant
            )
        }
        let result = await removal.result
        if let peers = try? await peerStore.loadPeers() {
            pairedPeers = peers
        }
        await erase.value
        Task { await broadcastCurrentHostLockState() }
        if case let .failure(error) = result {
            lastError = HostErrorNotice(area: .devices, message: HostKeychainProblem.deviceLeft.message, cause: error)
        }
        try result.get()
        history.clear()
        remoteSetup.lastJoin = nil
        await reconcileSharing()
    }

    private func endSessionOfRemovedPeer() -> (sessionID: UUID?, grant: DetachedFileWriteGrant?) {
        let sessionID = activeSessionID
        stopTunnelCongestionSampler()
        return (sessionID, clearActiveSessionState())
    }

    private func removeAccess(of publicKey: NoisePublicKey) async throws {
        if let activeServer = server {
            try await activeServer.revokePeer(publicKey: publicKey)
        } else {
            try await revokeMarkStore.saveMark(for: publicKey)
            try await peerStore.revokePeer(publicKey: publicKey)
            try await revokeMarkStore.clearMark(for: publicKey)
        }
    }
}
