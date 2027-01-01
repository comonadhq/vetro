import CoreProtocol
import Foundation

public enum PowerCallOutcome: Equatable, Sendable {
    case callerUnavailable
    case inputDisabled
    case hostDisarmed
    case rejected
    case accepted
}

public enum ActiveSessionHostUpdateOutcome: Equatable, Sendable {
    case sessionUnavailable
    case featureNotNegotiated
    case inputDisabled
    case hostDisarmed
    case rejected
    case accepted
}

struct ListenerEpochState {
    var current: UInt64
    var evicted: UInt64
}

struct TrackedAcceptedChannel {
    let listenerID: UUID
    let serverEpoch: UInt64
    let channel: any HostSessionWireChannel
}

extension HostSessionArbiter {
    func registerListenerEpoch(_ epoch: UInt64, for listenerID: UUID) {
        let previous = listenerEpochs[listenerID]
        listenerEpochs[listenerID] = ListenerEpochState(
            current: max(previous?.current ?? 0, epoch),
            evicted: previous?.evicted ?? 0
        )
    }

    func invalidateListener(_ listenerID: UUID) async {
        await closeListenerState(listenerID, nextState: nil, beforeEpoch: nil)
    }

    func advanceListenerEpoch(_ epoch: UInt64, for listenerID: UUID) async {
        guard let state = listenerEpochs[listenerID], epoch > state.evicted else {
            return
        }
        let nextState = ListenerEpochState(current: max(state.current, epoch), evicted: epoch)
        await closeListenerState(listenerID, nextState: nextState, beforeEpoch: epoch)
    }

    private func closeListenerState(
        _ listenerID: UUID,
        nextState: ListenerEpochState?,
        beforeEpoch: UInt64?
    ) async {
        if let nextState {
            listenerEpochs[listenerID] = nextState
        } else {
            listenerEpochs.removeValue(forKey: listenerID)
        }
        let shouldEvict: (UInt64) -> Bool = { epoch in
            beforeEpoch.map { epoch < $0 } ?? true
        }
        let unauthKeys = acceptedChannels.compactMap { key, entry in
            entry.listenerID == listenerID && shouldEvict(entry.serverEpoch) ? key : nil
        }
        let unauthChannels = unauthKeys.compactMap { acceptedChannels.removeValue(forKey: $0)?.channel }
        let pendingChannels = invalidatePendingHandshakes(forListener: listenerID, beforeEpoch: beforeEpoch)
        var activeToClose: ActiveConnection?
        if let active = activeConnection, active.listenerID == listenerID, shouldEvict(active.listenerEpoch) {
            activeToClose = active
            activeConnection = nil
            liveSessionIDs.remove(active.id)
            stopHeartbeatLoop(for: active.id)
            stopControlWriter(for: active.id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: active.id)
        }
        let inFlightWhois = activeToClose != nil ? Array(activeWhoisTasks.values) : []
        if activeToClose != nil {
            activeWhoisTasks.removeAll()
        }
        var displacedToClose: [ActiveConnection] = []
        for (id, displaced) in displacedConnections
            where displaced.listenerID == listenerID && shouldEvict(displaced.listenerEpoch) {
            displacedToClose.append(displaced)
            displacedConnections.removeValue(forKey: id)
            resumeDisplacementWaiters(for: id)
            liveSessionIDs.remove(id)
            stopHeartbeatLoop(for: id)
            stopControlWriter(for: id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: id)
        }
        for task in inFlightWhois {
            task.cancel()
        }
        await endWordLine { $0.route.listenerID == listenerID && shouldEvict($0.route.acceptedEpoch) }
        for channel in unauthChannels {
            await channel.close()
        }
        for channel in pendingChannels {
            await channel.close()
        }
        for displaced in displacedToClose {
            await displaced.mediaSender?.closeMedia()
            await displaced.channel.close()
        }
        if let activeToClose {
            await activeToClose.mediaSender?.closeMedia()
            await activeToClose.channel.close()
        }
    }

    func disconnectSessions(forTransportKind kind: PeerTransportKind) async {
        var toClose: [ActiveConnection] = []
        if let active = activeConnection, active.transportKind == kind {
            activeConnection = nil
            liveSessionIDs.remove(active.id)
            stopHeartbeatLoop(for: active.id)
            stopControlWriter(for: active.id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: active.id)
            toClose.append(active)
        }
        for (id, displaced) in displacedConnections where displaced.transportKind == kind {
            displacedConnections.removeValue(forKey: id)
            resumeDisplacementWaiters(for: id)
            liveSessionIDs.remove(id)
            stopHeartbeatLoop(for: id)
            stopControlWriter(for: id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: id)
            toClose.append(displaced)
        }
        for session in toClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
    }

    public func terminateSession(_ sessionID: UUID, cause: NetworkAdapterError) async {
        stopHeartbeatLoop(for: sessionID)
        stopControlWriter(for: sessionID, cause: cause)
        stopFrameDispatchLoop(for: sessionID)
        if let active = activeConnection, active.id == sessionID {
            activeConnection = nil
            liveSessionIDs.remove(sessionID)
            await active.mediaSender?.closeMedia()
            await active.channel.close()
            return
        }
        if let displaced = displacedConnections.removeValue(forKey: sessionID) {
            resumeDisplacementWaiters(for: sessionID)
            liveSessionIDs.remove(sessionID)
            await displaced.mediaSender?.closeMedia()
            await displaced.channel.close()
            return
        }
        liveSessionIDs.remove(sessionID)
    }

    public func resolvedSessionPhase(for sessionID: UUID) async -> SessionPhase? {
        await awaitDisplacementResolution(for: sessionID)
        return sessionPhase(for: sessionID)
    }

    public func sendFrameAfterPendingReconnect(
        _ frame: WireFrame,
        forSession sessionID: UUID
    ) async throws(NetworkAdapterError) {
        await awaitDisplacementResolution(for: sessionID)
        try await sendFrame(frame, forSession: sessionID)
    }

    public func tryPerformPowerCallForActiveSession(
        sessionID: UUID,
        performIfAuthorized: @Sendable () -> Bool?
    ) async -> PowerCallOutcome {
        await awaitDisplacementResolution(for: sessionID)
        guard let active = activeConnection,
              active.id == sessionID,
              active.stateMachine.hasExchangedHello
        else {
            return .callerUnavailable
        }
        guard case .active(_, inputEnabled: true, _) = active.stateMachine.phase else {
            return .inputDisabled
        }
        guard let accepted = performIfAuthorized() else {
            return .hostDisarmed
        }
        return accepted ? .accepted : .rejected
    }

    public func tryCommitHostUpdateRelaunchForActiveSession(
        sessionID: UUID,
        performIfAuthorized: @Sendable () -> Bool?
    ) async -> ActiveSessionHostUpdateOutcome {
        await awaitDisplacementResolution(for: sessionID)
        guard !isRejectingNewSessionsForUpdate,
              let active = activeConnection,
              active.id == sessionID,
              active.stateMachine.hasExchangedHello,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            return .sessionUnavailable
        }
        guard active.stateMachine.negotiatedFeatures?.contains(.hostRemoteUpdate) == true else {
            return .featureNotNegotiated
        }
        guard case .active(_, inputEnabled: true, _) = active.stateMachine.phase else {
            return .inputDisabled
        }
        guard let accepted = performIfAuthorized() else {
            return .hostDisarmed
        }
        guard accepted else {
            return .rejected
        }
        isRejectingNewSessionsForUpdate = true
        await endWordLine { _ in true }
        let unauthChannels = Array(acceptedChannels.values.map(\.channel))
        acceptedChannels.removeAll()
        var pendingToClose: [PendingHandshake] = []
        for (id, attempt) in pendingHandshakes {
            pendingToClose.append(attempt)
            pendingHandshakes[id]?.isInvalidated = true
        }
        for channel in unauthChannels {
            await channel.close()
        }
        for attempt in pendingToClose {
            await attempt.pendingMedia?.rollback()
            await attempt.channel.close()
        }
        return .accepted
    }

    public var isAcceptingNewSessions: Bool {
        !isRejectingNewSessionsForUpdate
    }

    public func resumeAcceptingNewSessionsAfterFailedUpdate() {
        isRejectingNewSessionsForUpdate = false
    }

    public func tryAuthorizeHostUpdateForActiveSession(
        sessionID: UUID,
        performIfAuthorized: @Sendable () -> Bool?
    ) async -> ActiveSessionHostUpdateOutcome {
        await awaitDisplacementResolution(for: sessionID)
        guard !isRejectingNewSessionsForUpdate,
              let active = activeConnection,
              active.id == sessionID,
              active.stateMachine.hasExchangedHello,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            return .sessionUnavailable
        }
        guard active.stateMachine.negotiatedFeatures?.contains(.hostRemoteUpdate) == true else {
            return .featureNotNegotiated
        }
        guard case .active(_, inputEnabled: true, _) = active.stateMachine.phase else {
            return .inputDisabled
        }
        guard let accepted = performIfAuthorized() else {
            return .hostDisarmed
        }
        return accepted ? .accepted : .rejected
    }

    func displacementWaiterCount(for sessionID: UUID) -> Int {
        displacementWaiters[sessionID]?.count ?? 0
    }

    func awaitDisplacementResolution(for sessionID: UUID) async {
        while displacedConnections[sessionID] != nil {
            await withCheckedContinuation { continuation in
                if displacedConnections[sessionID] == nil {
                    continuation.resume()
                } else {
                    displacementWaiters[sessionID, default: []].append(continuation)
                }
            }
        }
    }

    func resumeDisplacementWaiters(for sessionID: UUID) {
        let waiters = displacementWaiters.removeValue(forKey: sessionID) ?? []
        for waiter in waiters {
            waiter.resume()
        }
    }

    public func tunnelCongestion(forSession sessionID: UUID) async -> TunnelCongestionSample? {
        guard let active = activeConnection,
              active.id == sessionID,
              let mediaSender = active.mediaSender
        else {
            return nil
        }
        let sample = await mediaSender.congestionSample()
        let latestRTT = sessionHeartbeats[sessionID]?.latestRTT
        return sample.withControlRTT(latestRTT)
    }

    func startHeartbeatLoopIfNeeded(for sessionID: UUID, transportKind: PeerTransportKind) {
        guard transportKind.isCloudflareTunnel, controlHeartbeatPolicy.isEnabled else {
            return
        }
        stopHeartbeatLoop(for: sessionID)
        let heartbeat = ControlHeartbeat(policy: controlHeartbeatPolicy, now: .now)
        sessionHeartbeats[sessionID] = heartbeat
        let cadence = heartbeat.tickCadence
        heartbeatTasks[sessionID] = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: cadence)
                } catch {
                    return
                }
                guard let self else {
                    return
                }
                let keepRunning = await self.runHeartbeatTick(for: sessionID)
                if !keepRunning {
                    return
                }
            }
        }
    }

    func stopHeartbeatLoop(for sessionID: UUID) {
        heartbeatTasks.removeValue(forKey: sessionID)?.cancel()
        sessionHeartbeats.removeValue(forKey: sessionID)
        watchHold(false, sessionID: sessionID)
    }

    func startFrameDispatchLoop(for sessionID: UUID) {
        stopFrameDispatchLoop(for: sessionID)
        let (stream, continuation) = AsyncStream<SessionAction>.makeStream(
            bufferingPolicy: .bufferingOldest(maxPendingFrameActions)
        )
        frameDispatchContinuations[sessionID] = continuation
        frameDispatchTasks[sessionID] = Task { [weak self] in
            for await action in stream {
                guard !Task.isCancelled, let self, await self.isFrameDispatchSessionLive(sessionID) else {
                    break
                }
                if let handler = await self.frameHandler {
                    await handler(sessionID, action, self)
                }
            }
        }
    }

    func isFrameDispatchSessionLive(_ sessionID: UUID) -> Bool {
        guard liveSessionIDs.contains(sessionID) else {
            return false
        }
        return activeConnection?.id == sessionID || displacedConnections[sessionID] != nil
    }

    func enqueueOrDispatchSessionAction(
        _ action: SessionAction,
        sessionID: UUID,
        active: ActiveConnection
    ) async -> Bool {
        if case let .acceptControl(.device(.holding(isHolding))) = action {
            watchHold(isHolding, sessionID: sessionID)
            return true
        }
        if case .acceptMedia(.acceptAudio) = action {
            await frameHandler?(sessionID, action, self)
            return true
        }
        guard let continuation = frameDispatchContinuations[sessionID] else {
            if let frameHandler {
                await frameHandler(sessionID, action, self)
            }
            return true
        }
        if case .enqueued = continuation.yield(action) {
            return true
        }
        if activeConnection?.id == sessionID {
            activeConnection = nil
        }
        stopFrameDispatchLoop(for: sessionID)
        liveSessionIDs.remove(sessionID)
        await active.mediaSender?.closeMedia()
        await active.channel.close()
        return false
    }

    func stopFrameDispatchLoop(for sessionID: UUID) {
        frameDispatchContinuations.removeValue(forKey: sessionID)?.finish()
        frameDispatchTasks.removeValue(forKey: sessionID)?.cancel()
    }

    func interceptControlHeartbeatIfNeeded(_ frame: WireFrame, sessionID: UUID) async -> Bool {
        guard frame.channel == .control,
              let message = try? ControlMessage.decode(frame.payload),
              isHeartbeatControlMessage(message)
        else {
            return false
        }
        holdWatches[sessionID]?.lastHeard = waitClock.now()
        guard var heartbeat = sessionHeartbeats[sessionID] else {
            if case let .ping(timestampMs) = message {
                sendHeartbeatPong(timestampMs: timestampMs, forSession: sessionID)
            }
            return true
        }
        let action = heartbeat.receive(message, at: .now)
        sessionHeartbeats[sessionID] = heartbeat
        if case let .sendPong(timestampMs) = action {
            sendHeartbeatPong(timestampMs: timestampMs, forSession: sessionID)
        }
        return true
    }

    private func isHeartbeatControlMessage(_ message: ControlMessage) -> Bool {
        switch message {
        case let .ping(timestampMs), let .pong(timestampMs):
            ControlHeartbeat.isHeartbeatTag(timestampMs)
        case .hello, .welcome, .selectDisplay, .focusWindow, .requestKeyframe,
             .setInputEnabled, .clipboardFromHost, .revokeSession,
             .configureVirtualDisplay, .displaysUpdated, .listWindows,
             .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .audioState, .fileTransfer,
             .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .hostWakeInfo, .hostLockState, .requestUnlockChallenge, .unlockChallenge,
             .submitUnlockApproval, .unlockResult, .inputBlock,
             .searchMenuCommands, .menuSearchAnswer, .runMenuCommand, .menuRunResult,
             .setOnlyThisDisplay, .onlyThisDisplayState, .textFocus, .hostAddresses, .cleanup, .openApps, .hostStatus,
             .windows, .clipboard, .blackScreens, .touch,
             .approvalRequest, .approvalAnswer, .approvalEnded, .jobRequest, .jobState, .jobSign, .jobAnswerResult,
             .askRequest, .askState, .askReadiness, .macPrompt, .leaveField,
             .passwordFill, .biometricReconfirm, .device:
            false
        }
    }

    private func runHeartbeatTick(for sessionID: UUID) async -> Bool {
        guard let active = activeConnection, active.id == sessionID else {
            stopHeartbeatLoop(for: sessionID)
            return false
        }
        guard var heartbeat = sessionHeartbeats[sessionID] else {
            return false
        }
        let action = heartbeat.tick(at: .now)
        sessionHeartbeats[sessionID] = heartbeat
        switch action {
        case .none, .measuredRTT, .sendPong:
            return true
        case let .sendPing(timestampMs):
            sendHeartbeatPing(timestampMs: timestampMs, forSession: sessionID)
            return activeConnection?.id == sessionID
        case .expired:
            await terminateSession(sessionID, cause: .requestTimedOut)
            return false
        }
    }

    private func sendHeartbeatPing(timestampMs: UInt64, forSession sessionID: UUID) {
        guard let payload = try? ControlMessage.ping(timestampMs: timestampMs).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        enqueueFireAndForgetHostControlFrame(frame, forSession: sessionID)
    }

    private func sendHeartbeatPong(timestampMs: UInt64, forSession sessionID: UUID) {
        guard let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        enqueueFireAndForgetHostControlFrame(frame, forSession: sessionID, isHeartbeatAnswer: true)
    }
}
