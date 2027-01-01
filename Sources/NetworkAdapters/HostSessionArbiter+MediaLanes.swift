import CoreProtocol
import Foundation
import TransportCore

struct MediaRegistrationHooks: Sendable {
    let sessionRegistrar: HostSessionArbiter.MediaSubsessionRegistrar?
    let probeRegistrar: HostSessionArbiter.MediaProbeRegistrar?

    static let none = Self(sessionRegistrar: nil, probeRegistrar: nil)
}

struct QuicLane: Hashable {
    let sessionID: UUID
    let channel: ChannelKind
}

extension HostSessionArbiter {
    private static let maxQuicVideoFrames = 2

    func enqueueQuicMediaFrame(
        _ frame: WireFrame,
        forSession sessionID: UUID
    ) async throws(NetworkAdapterError) {
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            throw .connectionClosed
        }
        ensureControlWriter(for: sessionID)
        if frame.channel == .bulk {
            try await enqueueQuicBulkFrame(frame, forSession: sessionID)
            return
        }
        let packet = frame.channel == .video ? try? VideoFramePacket.decode(frame.payload) : nil
        if let packet {
            guard try await waitForQuicVideoSpace(packet, forSession: sessionID) else {
                return
            }
        }
        var queues = quicMediaQueues[sessionID] ?? Self.makeQuicMediaQueues()
        let outcome = queues.enqueue(frame, isKeyframe: packet?.isKeyframe == true)
        quicMediaQueues[sessionID] = queues
        if outcome == .frameTooLarge {
            throw .protocolViolation(
                .payloadTooLarge(
                    channel: frame.channel,
                    maxBytes: queues.limits.audioBytes,
                    actual: frame.payload.count
                )
            )
        }
        if !queues.isEmpty {
            resumeControlSendWaiter(for: sessionID)
        }
    }

    public func endSurface(_ revision: UInt64, forSession sessionID: UUID) async {
        let connection = activeConnection.flatMap { $0.id == sessionID ? $0 : nil } ?? displacedConnections[sessionID]
        guard let connection else {
            return
        }
        if let mediaSender = connection.mediaSender {
            await mediaSender.endSurface(revision)
            return
        }
        var queues = quicMediaQueues[sessionID] ?? Self.makeQuicMediaQueues()
        queues.endSurface(revision)
        quicMediaQueues[sessionID] = queues
        let lane = QuicLane(sessionID: sessionID, channel: .video)
        for waiter in quicSpaceWaiters.removeValue(forKey: lane) ?? [] {
            waiter.resume(returning: .success(()))
        }
    }

    func flushQuicAudio(forSession sessionID: UUID) {
        guard var queues = quicMediaQueues[sessionID] else {
            return
        }
        queues.flushAudio()
        quicMediaQueues[sessionID] = queues
    }

    func hasPendingQuicMedia(for sessionID: UUID) -> Bool {
        guard let queues = quicMediaQueues[sessionID] else {
            return false
        }
        return !queues.isEmpty
    }

    func dequeueQuicMediaFrame(for sessionID: UUID) -> WireFrame? {
        guard var queues = quicMediaQueues[sessionID],
              let frame = queues.dequeue()
        else {
            return nil
        }
        quicMediaQueues[sessionID] = queues
        if frame.channel == .bulk || frame.channel == .video {
            resumeNextQuicSpaceWaiter(on: frame.channel, for: sessionID)
        }
        return frame
    }

    func clearQuicMediaState(for sessionID: UUID, cause: NetworkAdapterError) {
        quicMediaQueues.removeValue(forKey: sessionID)
        for channel in [ChannelKind.video, .bulk] {
            let lane = QuicLane(sessionID: sessionID, channel: channel)
            for waiter in quicSpaceWaiters.removeValue(forKey: lane) ?? [] {
                waiter.resume(returning: .failure(cause))
            }
        }
    }

    private func waitForQuicVideoSpace(
        _ packet: VideoFramePacket,
        forSession sessionID: UUID
    ) async throws(NetworkAdapterError) -> Bool {
        while true {
            guard let active = activeConnection,
                  active.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(active)
            else {
                throw .connectionClosed
            }
            if quicMediaQueues[sessionID]?.refuses(surfaceRevision: packet.surfaceRevision) == true {
                return false
            }
            if packet.isKeyframe || pendingQuicVideoFrames(for: sessionID) < Self.maxQuicVideoFrames {
                return true
            }
            try await waitForQuicSpace(on: .video, for: sessionID)
        }
    }

    private func enqueueQuicBulkFrame(
        _ frame: WireFrame,
        forSession sessionID: UUID
    ) async throws(NetworkAdapterError) {
        while !Task.isCancelled {
            guard let active = activeConnection,
                  active.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(active)
            else {
                throw .connectionClosed
            }
            var queues = quicMediaQueues[sessionID] ?? Self.makeQuicMediaQueues()
            let outcome = queues.enqueue(frame, isKeyframe: false)
            quicMediaQueues[sessionID] = queues
            switch outcome {
            case .queued:
                resumeControlSendWaiter(for: sessionID)
                return
            case .bulkFull:
                try await waitForQuicSpace(on: .bulk, for: sessionID)
            case .frameTooLarge:
                throw .protocolViolation(
                    .payloadTooLarge(
                        channel: .bulk,
                        maxBytes: queues.limits.bulkBytes,
                        actual: frame.payload.count
                    )
                )
            case .notMediaChannel, .droppedVideoDelta, .droppedOldestAudio:
                return
            }
        }
        throw .connectionClosed
    }

    private static func makeQuicMediaQueues() -> MediaLaneQueues {
        MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: maxQuicVideoFrames))
    }

    private func pendingQuicVideoFrames(for sessionID: UUID) -> Int {
        quicMediaQueues[sessionID]?.snapshot.pendingVideoFrames ?? 0
    }

    private func waitForQuicSpace(
        on channel: ChannelKind,
        for sessionID: UUID
    ) async throws(NetworkAdapterError) {
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            guard let active = activeConnection,
                  active.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(active),
                  !Task.isCancelled
            else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            quicSpaceWaiters[QuicLane(sessionID: sessionID, channel: channel), default: []].append(continuation)
        }
        try result.get()
    }

    private func resumeNextQuicSpaceWaiter(on channel: ChannelKind, for sessionID: UUID) {
        let lane = QuicLane(sessionID: sessionID, channel: channel)
        guard var waiters = quicSpaceWaiters[lane], !waiters.isEmpty else {
            return
        }
        let next = waiters.removeFirst()
        quicSpaceWaiters[lane] = waiters.isEmpty ? nil : waiters
        next.resume(returning: .success(()))
    }
}

public extension HostSessionArbiter {
    func negotiatedFeatures(for sessionID: UUID) -> ProtocolFeatureSet? {
        guard let active = activeConnection, active.id == sessionID else {
            return nil
        }
        return active.stateMachine.negotiatedFeatures
    }
}
