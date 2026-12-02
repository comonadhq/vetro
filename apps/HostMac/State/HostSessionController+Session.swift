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

    func enqueueInputPolicyUpdate(
        supersedesPrevious: Bool = true,
        _ operation: @escaping @MainActor (UInt64) async -> Void
    ) async {
        if supersedesPrevious {
            inputPolicyEpoch &+= 1
        }
        let epoch = inputPolicyEpoch
        let previousTask = inputPolicyTask
        let nextTask = Task { @MainActor in
            await previousTask?.value
            guard inputPolicyEpoch == epoch else {
                return
            }
            await operation(epoch)
        }
        inputPolicyTask = nextTask
        await nextTask.value
    }

    func serializeOnInputPolicyQueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previousTask = inputPolicyTask
        let nextTask = Task { @MainActor in
            await previousTask?.value
            await operation()
        }
        inputPolicyTask = nextTask
        await nextTask.value
    }

    func applyInteractivePolicy(
        enabled: Bool,
        epoch: UInt64,
        releaseReason: InputReleaseReason?,
        notifyClient: Bool
    ) async {
        let targetSessionID = activeSessionID
        if enabled {
            await enableInteractivePolicy(for: targetSessionID, epoch: epoch)
        } else {
            await disableInteractivePolicy(for: targetSessionID, epoch: epoch, releaseReason: releaseReason)
        }
        guard inputPolicyEpoch == epoch else {
            return
        }
        let advertisedInputEnabled = enabled && activeSessionHasDisplayBounds && !isViewOnly && !isForcedViewOnly
        if notifyClient,
           activeSessionWelcomeSent,
           let targetSessionID,
           activeSessionID == targetSessionID,
           let payload = try? ControlMessage.setInputEnabled(advertisedInputEnabled).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await sessionArbiter?.sendFrame(frame, forSession: targetSessionID)
        }
        notifyBadgeObserver()
    }

    private func enableInteractivePolicy(for targetSessionID: UUID?, epoch: UInt64) async {
        await sessionArbiter?.setDefaultInputEnabled(true)
        guard inputPolicyEpoch == epoch, let targetSessionID, activeSessionID == targetSessionID else {
            return
        }
        let sessionInputEnabled = !isViewOnly && !isForcedViewOnly && activeSessionHasDisplayBounds
        try? await sessionArbiter?.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
        guard inputPolicyEpoch == epoch, activeSessionID == targetSessionID else {
            return
        }
        await inputEngine.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
    }

    private func disableInteractivePolicy(
        for targetSessionID: UUID?,
        epoch: UInt64,
        releaseReason: InputReleaseReason?
    ) async {
        if let releaseReason {
            await inputEngine.setInputEnabled(
                false,
                forSession: targetSessionID,
                releaseReason: releaseReason
            )
            guard inputPolicyEpoch == epoch else {
                return
            }
        }
        await sessionArbiter?.setDefaultInputEnabled(false)
        guard inputPolicyEpoch == epoch else {
            return
        }
        if let targetSessionID, activeSessionID == targetSessionID {
            try? await sessionArbiter?.setInputEnabled(false, forSession: targetSessionID)
        }
    }

    func applyExplicitPermissionCheck(releaseHeldInputsOnLoss: Bool) async {
        let accessibilityTrusted = accessibilityChecker.isAccessibilityTrusted()
        let screenGranted = screenRecordingChecker.isScreenRecordingGranted()
        screenRecordingBannerMessage = screenGranted
            ? nil
            : "Screen Recording permission is required to stream macOS displays."

        if accessibilityTrusted {
            let wasForced = isForcedViewOnly
            isForcedViewOnly = false
            accessibilityBannerMessage = nil
            notifyBadgeObserver()
            await enqueueInputPolicyUpdate(supersedesPrevious: wasForced) { [weak self] epoch in
                guard let self else {
                    return
                }
                await self.inputEngine.flushPendingReleasesIfTrusted()
                guard self.inputPolicyEpoch == epoch, wasForced else {
                    return
                }
                await self.applyInteractivePolicy(
                    enabled: !self.isViewOnly && !self.isForcedViewOnly,
                    epoch: epoch,
                    releaseReason: self.isViewOnly ? .viewOnlyEnabled : nil,
                    notifyClient: true
                )
            }
        } else {
            isForcedViewOnly = true
            isViewOnly = true
            accessibilityBannerMessage =
                "Accessibility permission is missing. Vetro Host is in forced view-only mode."
            notifyBadgeObserver()
            await enqueueInputPolicyUpdate { [weak self] epoch in
                guard let self else {
                    return
                }
                await self.applyInteractivePolicy(
                    enabled: false,
                    epoch: epoch,
                    releaseReason: releaseHeldInputsOnLoss ? .permissionRevoked : nil,
                    notifyClient: releaseHeldInputsOnLoss
                )
            }
        }
    }

    func handleSessionEvent(_ event: HostSessionEvent) async {
        switch event {
        case let .connected(session):
            let previousSessionID = activeSessionID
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
        case let .disconnected(sessionID, _, _):
            await inputEngine.endSession(sessionID, reason: .disconnect)
            guard activeSessionID == sessionID else {
                return
            }
            let wasQuickTunnel = activeTransportKind == .cloudflareQuickTunnel
            clearActiveSessionState()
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
        case let .acceptInput(event):
            guard activeSessionHasDisplayBounds, !isViewOnly, !isForcedViewOnly,
                  let phase = await host.sessionPhase(for: sessionID),
                  activeSessionID == sessionID, activeSessionHasDisplayBounds, !isViewOnly, !isForcedViewOnly else {
                return
            }
            do {
                try await inputEngine.handleInput(event, sessionID: sessionID, sessionPhase: phase)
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
            clearActiveSessionState()
            await inputEngine.endSession(sessionID, reason: .disconnect)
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
        case let .selectDisplay(displayID):
            if let switched = try? await captureCoordinator.selectDisplay(displayID, ownerID: sessionID),
               activeSessionID == sessionID {
                await inputEngine.updateDisplayBounds(displayBoundsResolver(switched.id))
            }
        case .requestKeyframe:
            await captureCoordinator.requestKeyframe()
        case let .ping(timestampMs):
            if let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        case .welcome, .focusWindow, .setInputEnabled, .pong, .clipboardText, .revokeSession:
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
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self,
                  let effectiveInputEnabled = await self.syncStableSessionInputState(for: sessionID, on: host)
            else {
                return
            }
            do {
                let payload = try ControlMessage.welcome(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: self.hostDisplayName,
                    displays: displays,
                    inputEnabled: effectiveInputEnabled
                ).encode()
                let frame = try WireFrame(channel: .control, payload: payload)
                try await host.sendFrame(frame, forSession: sessionID)
            } catch {
                await self.handleWelcomeFailure(error, for: sessionID, on: host)
                return
            }
            guard self.activeSessionID == sessionID else {
                return
            }
            self.activeSessionWelcomeSent = true
            if welcomeGate.markWelcomeSent() {
                await self.captureCoordinator.requestKeyframe()
            }
        }
    }

    private func handleWelcomeFailure(_ error: Error, for sessionID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == sessionID else {
            return
        }
        activeSessionHasDisplayBounds = false
        isCaptureActive = false
        activeSessionWelcomeSent = false
        lastErrorMessage = "\(error)"
        await syncSessionInputState(false, for: sessionID, on: host)
        await captureCoordinator.stop(ownerID: sessionID)
    }

    private func syncStableSessionInputState(for sessionID: UUID, on host: HostSessionArbiter) async -> Bool? {
        while activeSessionID == sessionID {
            let targetInputEnabled = activeSessionHasDisplayBounds && !isViewOnly && !isForcedViewOnly
            await syncSessionInputState(targetInputEnabled, for: sessionID, on: host)
            guard activeSessionID == sessionID else {
                return nil
            }
            let latestInputEnabled = activeSessionHasDisplayBounds && !isViewOnly && !isForcedViewOnly
            if latestInputEnabled == targetInputEnabled {
                return latestInputEnabled
            }
        }
        return nil
    }

    private func syncSessionInputState(_ enabled: Bool, for sessionID: UUID, on host: HostSessionArbiter) async {
        if enabled {
            try? await host.setInputEnabled(true, forSession: sessionID)
            guard activeSessionID == sessionID, !isViewOnly, !isForcedViewOnly, activeSessionHasDisplayBounds else {
                return
            }
            await inputEngine.setInputEnabled(true, forSession: sessionID)
        } else {
            await inputEngine.setInputEnabled(false, forSession: sessionID)
            guard activeSessionID == sessionID else {
                return
            }
            try? await host.setInputEnabled(false, forSession: sessionID)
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
