import CoreProtocol
import Foundation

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
        }
        var displacedToClose: [ActiveConnection] = []
        for (id, displaced) in displacedConnections where displaced.listenerID == listenerID {
            displacedToClose.append(displaced)
            displacedConnections.removeValue(forKey: id)
            liveSessionIDs.remove(id)
            stopHeartbeatLoop(for: id)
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
            toClose.append(active)
        }
        for (id, displaced) in displacedConnections where displaced.transportKind == kind {
            displacedConnections.removeValue(forKey: id)
            liveSessionIDs.remove(id)
            stopHeartbeatLoop(for: id)
            toClose.append(displaced)
        }
        for session in toClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
    }

    public func terminateSession(_ sessionID: UUID, cause _: NetworkAdapterError) async {
        stopHeartbeatLoop(for: sessionID)
        guard let active = activeConnection, active.id == sessionID else {
            return
        }
        activeConnection = nil
        liveSessionIDs.remove(sessionID)
        await active.mediaSender?.closeMedia()
        await active.channel.close()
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

    func interceptControlHeartbeatIfNeeded(_ frame: WireFrame, sessionID: UUID) async -> Bool {
        guard frame.channel == .control,
              let message = try? ControlMessage.decode(frame.payload),
              isHeartbeatControlMessage(message)
        else {
            return false
        }
        guard var heartbeat = sessionHeartbeats[sessionID] else {
            if case let .ping(timestampMs) = message {
                await sendHeartbeatPong(timestampMs: timestampMs, forSession: sessionID)
            }
            return true
        }
        let action = heartbeat.receive(message, at: .now)
        sessionHeartbeats[sessionID] = heartbeat
        if case let .sendPong(timestampMs) = action {
            await sendHeartbeatPong(timestampMs: timestampMs, forSession: sessionID)
        }
        return true
    }

    private func isHeartbeatControlMessage(_ message: ControlMessage) -> Bool {
        switch message {
        case let .ping(timestampMs), let .pong(timestampMs):
            ControlHeartbeat.isHeartbeatTag(timestampMs)
        case .hello, .welcome, .selectDisplay, .focusWindow, .requestKeyframe,
             .setInputEnabled, .clipboardText, .revokeSession:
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
            await sendHeartbeatPing(timestampMs: timestampMs, forSession: sessionID)
            return activeConnection?.id == sessionID
        case .expired:
            await terminateSession(sessionID, cause: .requestTimedOut)
            return false
        }
    }

    private func sendHeartbeatPing(timestampMs: UInt64, forSession sessionID: UUID) async {
        guard let payload = try? ControlMessage.ping(timestampMs: timestampMs).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        do {
            try await sendFrame(frame, forSession: sessionID)
        } catch {
            await terminateSession(sessionID, cause: error)
        }
    }

    private func sendHeartbeatPong(timestampMs: UInt64, forSession sessionID: UUID) async {
        guard let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        do {
            try await sendFrame(frame, forSession: sessionID)
        } catch {
            await terminateSession(sessionID, cause: error)
        }
    }
}
