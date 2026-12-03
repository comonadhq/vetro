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
                    offer.pendingManualSAS = request.shortAuthenticationString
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
                offer.pendingManualSAS = nil
                activePairingOffer = offer
            }
            waiter.continuation.resume(returning: approved)
        } else if var offer = activePairingOffer {
            offer.pendingManualSAS = nil
            activePairingOffer = offer
        }
    }

    func handleSessionEvent(_ event: HostSessionEvent) async {
        switch event {
        case let .connected(session):
            let previousSessionID = activeSessionID
            stopTunnelCongestionSampler()
            activeSessionID = session.sessionID
            activeTransportKind = session.transportKind
            activeSessionHasDisplayBounds = false
            activeSessionWelcomeSent = false
            activePeerPublicKey = session.peerPublicKey
            activeShortAuthenticationString = session.shortAuthenticationString
            activePairingOffer = nil
            if let previousSessionID, previousSessionID != session.sessionID {
                await captureCoordinator.stop(ownerID: previousSessionID)
            }
            guard activeSessionID == session.sessionID else { return }
            if session.transportKind == .cloudflareQuickTunnel {
                await recordQuickTunnelSessionActivity()
                guard activeSessionID == session.sessionID else { return }
            }
            await serializeOnInputPolicyQueue { [weak self] in
                guard let self, self.activeSessionID == session.sessionID else { return }
                await self.inputEngine.activateSession(session.sessionID, inputEnabled: false)
            }
            guard activeSessionID == session.sessionID else { return }
            let latestPeers = await (try? peerStore.loadPeers()) ?? []
            guard activeSessionID == session.sessionID else { return }
            pairedPeers = latestPeers
            activePeerName = latestPeers.first { $0.publicKeyHex == session.peerPublicKey.hexString }?.name ?? session
                .peerID
            isSharingBadgeVisible = true
            notifyBadgeObserver()
            startTunnelCongestionSamplerIfNeeded(for: session.sessionID, transportKind: session.transportKind)
        case let .disconnected(sessionID, _, _):
            let wasActive = activeSessionID == sessionID
            let wasQuickTunnel = wasActive && activeTransportKind == .cloudflareQuickTunnel
            if wasActive {
                stopTunnelCongestionSampler()
                clearActiveSessionState()
            }
            await endSessionSerialized(sessionID, reason: .disconnect)
            await captureCoordinator.stop(ownerID: sessionID)
            if wasQuickTunnel {
                await recordQuickTunnelSessionActivity()
            }
        }
    }

    func handleSessionAction(sessionID: UUID, action: SessionAction, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        switch action {
        case let .acceptInput(surfaceInput):
            guard activeSessionHasDisplayBounds, !isViewOnly, !isForcedViewOnly,
                  let phase = await host.sessionPhase(for: sessionID),
                  activeSessionID == sessionID, activeSessionHasDisplayBounds, !isViewOnly, !isForcedViewOnly else {
                return
            }
            do {
                try await inputEngine.handleInput(surfaceInput.event, sessionID: sessionID, sessionPhase: phase)
            } catch InputEngineError.accessibilityPermissionMissing {
                await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
            } catch InputEngineError.protocolViolation(.inputDisabledByHost), InputEngineError.sessionInactive {
                return
            } catch {
                lastErrorMessage = "\(error)"
            }
        case let .acceptControl(message):
            await handleControlMessage(message, sessionID: sessionID, on: host)
        case .acceptMediaFrame:
            break
        case .terminate:
            guard activeSessionID == sessionID else {
                return
            }
            stopTunnelCongestionSampler()
            clearActiveSessionState()
            await endSessionSerialized(sessionID, reason: .disconnect)
            await captureCoordinator.stop(ownerID: sessionID)
        }
    }

    func handleControlMessage(_ message: ControlMessage, sessionID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        switch message {
        case let .hello(_, deviceName, supportsHEVC):
            await handleHello(deviceName: deviceName, supportsHEVC: supportsHEVC, sessionID: sessionID, on: host)
        case let .selectDisplay(_, displayID):
            if let switched = try? await captureCoordinator.selectDisplay(displayID, ownerID: sessionID),
               activeSessionID == sessionID {
                await inputEngine.updateDisplayBounds(displayBoundsResolver(switched.id))
            }
        case .requestKeyframe:
            await captureCoordinator.requestKeyframe(ownerID: sessionID)
        case let .ping(timestampMs):
            if let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        case .welcome, .focusWindow, .setInputEnabled, .pong, .clipboardText, .revokeSession,
             .configureVirtualDisplay, .displaysUpdated, .listWindows,
             .windowList, .surfaceChanged, .requestSurfaceSync:
            break
        }
    }

    private func handleHello(
        deviceName: String,
        supportsHEVC: Bool,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        activePeerName = deviceName
        let displays = await (try? captureCoordinator.listDisplays()) ?? []
        guard activeSessionID == sessionID else {
            return
        }
        let welcomeGate = WelcomeFrameGate()
        await startCaptureForActiveSession(
            for: sessionID,
            codec: supportsHEVC ? .hevc : .h264,
            welcomeGate: welcomeGate
        )
        var preparedInputEnabled: Bool?
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self else {
                return
            }
            preparedInputEnabled = await self.syncStableSessionInputState(for: sessionID, on: host)
        }
        guard let effectiveInputEnabled = preparedInputEnabled, activeSessionID == sessionID else {
            return
        }
        do {
            let payload = try ControlMessage.welcome(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: hostDisplayName,
                displays: displays,
                inputEnabled: effectiveInputEnabled
            ).encode()
            let frame = try WireFrame(channel: .control, payload: payload)
            try await host.sendFrame(frame, forSession: sessionID)
        } catch {
            await handleWelcomeFailure(error, for: sessionID, on: host)
            return
        }
        guard activeSessionID == sessionID else {
            return
        }
        activeSessionWelcomeSent = true
        if welcomeGate.markWelcomeSent() {
            await captureCoordinator.requestKeyframe(ownerID: sessionID)
        }
        let currentAdvertisedInputEnabled = activeSessionHasDisplayBounds && !isViewOnly && !isForcedViewOnly
        if currentAdvertisedInputEnabled != effectiveInputEnabled,
           let payload = try? ControlMessage.setInputEnabled(currentAdvertisedInputEnabled).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await host.sendFrame(frame, forSession: sessionID)
        }
    }

    private func handleWelcomeFailure(_ error: Error, for sessionID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        activeSessionHasDisplayBounds = false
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
            lastErrorMessage = "\(error)"
        }
    }

    private var activeCaptureProfile: TransportProfile {
        switch activeTransportKind {
        case .localNetwork:
            .localNetwork
        case .tailscaleDirect:
            .tailscaleDirect
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            .cloudflareTunnel
        }
    }

    private func startCaptureForActiveSession(
        for sessionID: UUID,
        codec: VideoCodec,
        welcomeGate: WelcomeFrameGate
    ) async {
        guard activeSessionID == sessionID, let arbiter = sessionArbiter else {
            return
        }
        do {
            let display = try await captureCoordinator.start(
                ownerID: sessionID,
                displayID: nil,
                codec: codec,
                profile: activeCaptureProfile,
                onEncodedPacket: { packet in
                    guard welcomeGate.shouldForwardPacket(isKeyframe: packet.isKeyframe),
                          let encoded = try? packet.encode(),
                          let frame = try? WireFrame(channel: .video, payload: encoded)
                    else {
                        return
                    }
                    try? await arbiter.sendFrame(frame, forSession: sessionID)
                }
            )
            guard activeSessionID == sessionID, isSharingBadgeVisible else {
                await captureCoordinator.stop(ownerID: sessionID)
                return
            }
            await inputEngine.updateDisplayBounds(displayBoundsResolver(display.id))
            guard activeSessionID == sessionID, isSharingBadgeVisible else {
                await captureCoordinator.stop(ownerID: sessionID)
                return
            }
            activeSessionHasDisplayBounds = true
            isCaptureActive = true
        } catch CaptureError.encoderInvalidated {
            if activeSessionID == sessionID {
                activeSessionHasDisplayBounds = false
                isCaptureActive = false
            }
        } catch CaptureError.screenRecordingPermissionDenied {
            if activeSessionID == sessionID {
                activeSessionHasDisplayBounds = false
                isCaptureActive = false
                screenRecordingBannerMessage = "Screen Recording permission is required to stream macOS displays."
            }
        } catch {
            guard activeSessionID == sessionID else {
                return
            }
            if codec == .hevc, isSharingBadgeVisible {
                await startCaptureForActiveSession(for: sessionID, codec: .h264, welcomeGate: welcomeGate)
                return
            }
            activeSessionHasDisplayBounds = false
            isCaptureActive = false
            lastErrorMessage = "\(error)"
        }
    }
}
