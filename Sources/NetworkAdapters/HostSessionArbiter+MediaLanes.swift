import CoreProtocol
import Foundation
import TransportCore

extension HostSessionArbiter {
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
        var queues = quicMediaQueues[sessionID] ?? MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: 2))
        let isKeyframe = frame.channel == .video ? Self.isVideoKeyframe(frame) : false
        let outcome = queues.enqueue(frame, isKeyframe: isKeyframe)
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
        if frame.channel == .bulk {
            resumeNextQuicBulkWaiter(for: sessionID)
        }
        return frame
    }

    func clearQuicMediaState(for sessionID: UUID, cause: NetworkAdapterError) {
        quicMediaQueues.removeValue(forKey: sessionID)
        let waiters = quicBulkSpaceWaiters.removeValue(forKey: sessionID) ?? []
        for waiter in waiters {
            waiter.resume(returning: .failure(cause))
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
            var queues = quicMediaQueues[sessionID] ?? MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: 2))
            let outcome = queues.enqueue(frame, isKeyframe: false)
            quicMediaQueues[sessionID] = queues
            switch outcome {
            case .queued:
                resumeControlSendWaiter(for: sessionID)
                return
            case .bulkFull:
                try await waitForQuicBulkSpace(for: sessionID)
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

    private func waitForQuicBulkSpace(for sessionID: UUID) async throws(NetworkAdapterError) {
        let result: Result<Void, NetworkAdapterError> = await withCheckedContinuation { continuation in
            guard let active = activeConnection,
                  active.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(active),
                  !Task.isCancelled
            else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            quicBulkSpaceWaiters[sessionID, default: []].append(continuation)
        }
        try result.get()
    }

    private func resumeNextQuicBulkWaiter(for sessionID: UUID) {
        guard var waiters = quicBulkSpaceWaiters[sessionID], !waiters.isEmpty else {
            return
        }
        let next = waiters.removeFirst()
        quicBulkSpaceWaiters[sessionID] = waiters.isEmpty ? nil : waiters
        next.resume(returning: .success(()))
    }

    private static func isVideoKeyframe(_ frame: WireFrame) -> Bool {
        guard frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) else {
            return false
        }
        return packet.isKeyframe
    }
}
