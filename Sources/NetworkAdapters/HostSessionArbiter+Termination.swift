import CoreProtocol
import Foundation

public enum ActiveSessionSleepOutcome: Equatable, Sendable {
    case sessionUnavailable
    case inputDisabled
    case hostDisarmed
    case sleepRejected
    case sleepAccepted
}

extension HostSessionArbiter {
    func invalidateListener(_ listenerID: UUID) async {
        listenerEpochs.removeValue(forKey: listenerID)
        let unauthChannels = acceptedChannels.filter { $0.value.listenerID == listenerID }.map(\.value.channel)
        for key in acceptedChannels.keys where acceptedChannels[key]?.listenerID == listenerID {
            acceptedChannels.removeValue(forKey: key)
        }
        let pendingChannels = invalidatePendingHandshakes(forListener: listenerID)
        let inFlightWhois = Array(activeWhoisTasks.values)
        if activeConnection?.listenerID == listenerID {
            activeWhoisTasks.removeAll()
        }
        var activeToClose: ActiveConnection?
        if let active = activeConnection, active.listenerID == listenerID {
            activeToClose = active
            activeConnection = nil
            liveSessionIDs.remove(active.id)
            stopHeartbeatLoop(for: active.id)
            stopControlWriter(for: active.id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: active.id)
        }
        var displacedToClose: [ActiveConnection] = []
        for (id, displaced) in displacedConnections where displaced.listenerID == listenerID {
            displacedToClose.append(displaced)
            displacedConnections.removeValue(forKey: id)
            resumeDisplacementWaiters(for: id)
            liveSessionIDs.remove(id)
            stopHeartbeatLoop(for: id)
            stopControlWriter(for: id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: id)
        }
        for task in inFlightWhois where activeToClose != nil {
            task.cancel()
        }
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
        guard let active = activeConnection, active.id == sessionID else {
            return
        }
        activeConnection = nil
        liveSessionIDs.remove(sessionID)
        await active.mediaSender?.closeMedia()
        await active.channel.close()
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

    public func tryPerformSleepForActiveSession(
        sessionID: UUID,
        performIfAuthorized: @Sendable () -> Bool?
    ) async -> ActiveSessionSleepOutcome {
        await awaitDisplacementResolution(for: sessionID)
        guard let active = activeConnection,
              active.id == sessionID,
              active.stateMachine.hasExchangedHello
        else {
            return .sessionUnavailable
        }
        guard case .active(_, inputEnabled: true, _) = active.stateMachine.phase else {
            return .inputDisabled
        }
        guard let accepted = performIfAuthorized() else {
            return .hostDisarmed
        }
        return accepted ? .sleepAccepted : .sleepRejected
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
             .clientActivity, .setAudioEnabled, .audioState, .fileTransfer,
             .setClipboardSync, .clipboardPush, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult:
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
        enqueueFireAndForgetHostControlFrame(frame, forSession: sessionID)
    }

    func enqueueHostControlFrame(
        _ frame: WireFrame,
        forSession sessionID: UUID,
        isAuthorized: (@Sendable () -> Bool)? = nil
    ) async throws(NetworkAdapterError) -> Bool {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { throw .connectionClosed }
        if let isAuthorized, !isAuthorized() { return false }
        ensureControlWriter(for: sessionID)
        let result: Result<Bool, NetworkAdapterError> = await withCheckedContinuation { continuation in
            guard let current = activeConnection,
                  current.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(current)
            else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            if let isAuthorized, !isAuthorized() {
                continuation.resume(returning: .success(false))
                return
            }
            let queued = QueuedHostControlSend(frame: frame, continuation: continuation, isAuthorized: isAuthorized)
            controlSendQueues[sessionID, default: []].append(queued)
            resumeControlSendWaiter(for: sessionID)
        }
        return try result.get()
    }

    func enqueueFireAndForgetHostControlFrame(_ frame: WireFrame, forSession sessionID: UUID) {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return }
        ensureControlWriter(for: sessionID)
        let queued = QueuedHostControlSend(frame: frame, continuation: nil, isAuthorized: nil)
        controlSendQueues[sessionID, default: []].append(queued)
        resumeControlSendWaiter(for: sessionID)
    }

    func stopControlWriter(for sessionID: UUID, cause: NetworkAdapterError) {
        controlWriterTasks.removeValue(forKey: sessionID)?.task.cancel()
        resumeControlSendWaiter(for: sessionID)
        clearQuicMediaState(for: sessionID, cause: cause)
        let pending = controlSendQueues.removeValue(forKey: sessionID) ?? []
        for item in pending {
            item.continuation?.resume(returning: .failure(cause))
        }
    }

    func ensureControlWriter(for sessionID: UUID) {
        guard controlWriterTasks[sessionID] == nil else {
            return
        }
        let writerID = UUID()
        let task = Task<Void, Never> { [weak self] in
            await self?.runHostControlWriter(for: sessionID, writerID: writerID)
        }
        controlWriterTasks[sessionID] = (id: writerID, task: task)
    }

    private func runHostControlWriter(for sessionID: UUID, writerID: UUID) async {
        defer {
            if controlWriterTasks[sessionID]?.id == writerID {
                controlWriterTasks.removeValue(forKey: sessionID)
            }
        }
        while !Task.isCancelled {
            guard let item = await nextQueuedHostControlSend(for: sessionID) else {
                return
            }
            if let isAuthorized = item.isAuthorized, !isAuthorized() {
                item.continuation?.resume(returning: .success(false))
                continue
            }
            let result = await performSingleHostControlSend(
                item.frame, forSession: sessionID, isAuthorized: item.isAuthorized
            )
            item.continuation?.resume(returning: result.map { true })
            if case let .failure(error) = result {
                await terminateSession(sessionID, cause: error)
                return
            }
        }
    }

    private func performSingleHostControlSend(
        _ frame: WireFrame,
        forSession sessionID: UUID,
        isAuthorized: (@Sendable () -> Bool)?
    ) async -> Result<Void, NetworkAdapterError> {
        guard var active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { return .failure(.connectionClosed) }
        let ciphertext: Data
        do {
            ciphertext = try active.transport.encrypt(frame.encode())
        } catch { return .failure(.noise(error)) }
        activeConnection = active
        let channel = active.channel
        let interceptor = controlWriteInterceptor
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { Task { await channel.close() } })
        let deadline = deadlineFromNow(seconds: writeTimeoutSeconds)
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(
                deadline,
                lifetime: lifetime,
                onTimeout: { [weak self] in await self?.terminateSession(sessionID, cause: .requestTimedOut) },
                send: {
                    if let isAuthorized, !isAuthorized() { throw NetworkAdapterError.connectionClosed }
                    if let interceptor {
                        try await interceptor(ciphertext) { () async throws(NetworkAdapterError) in
                            if let isAuthorized, !isAuthorized() { throw .connectionClosed }
                            try await channel.sendEncryptedFrame(ciphertext)
                        }
                    } else {
                        try await channel.sendEncryptedFrame(ciphertext)
                    }
                }
            )
            return .success(())
        } catch { return .failure(error) }
    }

    private func nextQueuedHostControlSend(for sessionID: UUID) async -> QueuedHostControlSend? {
        while !Task.isCancelled {
            if displacedConnections[sessionID] != nil {
                await awaitDisplacementResolution(for: sessionID)
                continue
            }
            if var queue = controlSendQueues[sessionID], !queue.isEmpty {
                let first = queue.removeFirst()
                controlSendQueues[sessionID] = queue
                return first
            }
            if let mediaFrame = dequeueQuicMediaFrame(for: sessionID) {
                return QueuedHostControlSend(frame: mediaFrame, continuation: nil, isAuthorized: nil)
            }
            guard activeConnection?.id == sessionID else {
                return nil
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let hasPendingControl = !(controlSendQueues[sessionID]?.isEmpty ?? true)
                let hasPendingMedia = hasPendingQuicMedia(for: sessionID)
                let sessionLost = activeConnection?.id != sessionID && displacedConnections[sessionID] == nil
                if Task.isCancelled || sessionLost || hasPendingControl || hasPendingMedia {
                    continuation.resume()
                } else {
                    controlSendWaiters[sessionID] = continuation
                }
            }
        }
        return nil
    }

    func resumeControlSendWaiter(for sessionID: UUID) {
        controlSendWaiters.removeValue(forKey: sessionID)?.resume()
    }
}
