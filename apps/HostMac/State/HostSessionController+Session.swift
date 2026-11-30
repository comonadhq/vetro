import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import Synchronization

private final class WelcomeFrameGate: Sendable {
    private let state = Mutex<(welcomeSent: Bool, droppedPacket: Bool)>((false, false))

    func shouldForwardPacket() -> Bool {
        state.withLock { current in
            if current.welcomeSent {
                return true
            }
            current.droppedPacket = true
            return false
        }
    }

    func markWelcomeSent() -> Bool {
        state.withLock { current in
            current.welcomeSent = true
            return current.droppedPacket
        }
    }
}

extension HostSessionController {
    func installServerCallbacks(on activeServer: HostQuicServer) async {
        await activeServer.setManualSASVerifier { [weak self] request in
            guard let self else {
                return false
            }
            return await self.awaitManualSASConfirmation(request)
        }
        await activeServer.setSessionEventHandler { [weak self] event in
            await self?.handleSessionEvent(event)
        }
        await activeServer.setFrameHandler { [weak self] sessionID, action, host in
            await self?.handleSessionAction(sessionID: sessionID, action: action, on: host)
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
           let targetSessionID,
           activeSessionID == targetSessionID,
           let payload = try? ControlMessage.setInputEnabled(advertisedInputEnabled).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await server?.sendFrame(frame, forSession: targetSessionID)
        }
        notifyBadgeObserver()
    }

    private func enableInteractivePolicy(for targetSessionID: UUID?, epoch: UInt64) async {
        await server?.setDefaultInputEnabled(true)
        guard inputPolicyEpoch == epoch, let targetSessionID, activeSessionID == targetSessionID else {
            return
        }
        let sessionInputEnabled = !isViewOnly && !isForcedViewOnly && activeSessionHasDisplayBounds
        try? await server?.setInputEnabled(sessionInputEnabled, forSession: targetSessionID)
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
        await server?.setDefaultInputEnabled(false)
        guard inputPolicyEpoch == epoch else {
            return
        }
        if let targetSessionID, activeSessionID == targetSessionID {
            try? await server?.setInputEnabled(false, forSession: targetSessionID)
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
            activeSessionHasDisplayBounds = false
            activePeerPublicKey = session.peerPublicKey
            activeShortAuthenticationString = session.shortAuthenticationString
            activePairingOffer = nil
            await inputEngine.activateSession(session.sessionID, inputEnabled: false)
            if let previousSessionID, previousSessionID != session.sessionID {
                await captureCoordinator.stop(ownerID: previousSessionID)
            }
            let latestPeers = await (try? peerStore.loadPeers()) ?? []
            guard activeSessionID == session.sessionID else {
                return
            }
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
            clearActiveSessionState()
            await captureCoordinator.stop(ownerID: sessionID)
        }
    }

    func handleSessionAction(sessionID: UUID, action: SessionAction, on host: HostQuicServer) async {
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

    func handleControlMessage(_ message: ControlMessage, sessionID: UUID, on host: HostQuicServer) async {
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
        on host: HostQuicServer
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
        guard activeSessionID == sessionID else {
            return
        }
        let effectiveInputEnabled = activeSessionHasDisplayBounds && !isViewOnly && !isForcedViewOnly
        if !effectiveInputEnabled {
            await syncSessionInputDisabled(for: sessionID)
        }
        guard activeSessionID == sessionID else {
            return
        }
        if let payload = try? ControlMessage.welcome(
               protocolVersion: ControlMessage.currentProtocolVersion,
               hostName: hostDisplayName,
               displays: displays,
               inputEnabled: effectiveInputEnabled
           ).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await host.sendFrame(frame, forSession: sessionID)
        }
        if welcomeGate.markWelcomeSent(), activeSessionID == sessionID {
            await captureCoordinator.requestKeyframe()
        }
    }

    private func startCaptureForActiveSession(
        for sessionID: UUID,
        codec: VideoCodec,
        welcomeGate: WelcomeFrameGate
    ) async {
        guard activeSessionID == sessionID, let hostServer = server else {
            return
        }
        do {
            let display = try await captureCoordinator.start(
                ownerID: sessionID,
                displayID: nil,
                codec: codec,
                profile: .localNetwork,
                onEncodedPacket: { packet in
                    guard welcomeGate.shouldForwardPacket(),
                          let encoded = try? packet.encode(),
                          let frame = try? WireFrame(channel: .video, payload: encoded)
                    else {
                        return
                    }
                    try? await hostServer.sendFrame(frame, forSession: sessionID)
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
            await enableInputAfterCaptureBoundsReady(for: sessionID)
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

    func clearActiveSessionState() {
        isSharingBadgeVisible = false
        isCaptureActive = false
        activeSessionID = nil
        activeSessionHasDisplayBounds = false
        activePeerPublicKey = nil
        activePeerName = nil
        activeShortAuthenticationString = nil
        notifyBadgeObserver()
    }

    private func enableInputAfterCaptureBoundsReady(for sessionID: UUID) async {
        guard !isViewOnly, !isForcedViewOnly else {
            return
        }
        await enqueueInputPolicyUpdate(supersedesPrevious: false) { [weak self] epoch in
            guard let self,
                  self.inputPolicyEpoch == epoch,
                  self.activeSessionID == sessionID,
                  !self.isViewOnly,
                  !self.isForcedViewOnly,
                  self.activeSessionHasDisplayBounds
            else {
                return
            }
            try? await self.server?.setInputEnabled(true, forSession: sessionID)
            guard self.inputPolicyEpoch == epoch, self.activeSessionID == sessionID else {
                return
            }
            await self.inputEngine.setInputEnabled(true, forSession: sessionID)
        }
    }

    private func syncSessionInputDisabled(for sessionID: UUID) async {
        await enqueueInputPolicyUpdate(supersedesPrevious: false) { [weak self] epoch in
            guard let self,
                  self.inputPolicyEpoch == epoch,
                  self.activeSessionID == sessionID,
                  !self.activeSessionHasDisplayBounds || self.isViewOnly || self.isForcedViewOnly
            else {
                return
            }
            await self.inputEngine.setInputEnabled(false, forSession: sessionID)
            guard self.inputPolicyEpoch == epoch, self.activeSessionID == sessionID else {
                return
            }
            try? await self.server?.setInputEnabled(false, forSession: sessionID)
        }
    }

    func notifyBadgeObserver() {
        onSharingBadgeChange?(isSharingBadgeVisible, isViewOnly)
    }
}
