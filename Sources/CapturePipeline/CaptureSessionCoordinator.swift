#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import RateControl
    import Synchronization

    public actor CaptureSessionCoordinator {
        public typealias EncoderFactory = @Sendable (VideoEncoderConfiguration) throws(CaptureError)
            -> any VideoFrameEncoder
        public typealias PacketHandler = @Sendable (VideoFramePacket) async -> Void

        let captureSource: any DisplayCaptureSource
        let encoderFactory: EncoderFactory

        var captureEpoch: UInt64 = 0
        var activeOwnerID: UUID?
        var activeStreamID: UUID?
        var encoder: (any VideoFrameEncoder)?
        var rateController: AdaptiveRateController?
        var packetHandler: PacketHandler?
        var currentCodec: VideoCodec = .hevc
        var currentProfile: TransportProfile = .localNetwork
        var dropUntilKeyframe = false
        var pendingForceKeyframe = true
        var isEncodingFrame = false
        var activeSurfaceRevision: UInt64 = 1
        var activeWindowIdentity: WindowIdentity?
        var lastWindowGeometry: CapturedWindowFrameGeometry?
        var isUpdatingWindowGeometry = false
        var lastInactiveReason: InactiveStreamRecord?

        public internal(set) var activeDisplay: DisplayDescriptor?
        public internal(set) var isCapturing = false
        public internal(set) var encodedFrameCount: UInt64 = 0
        public internal(set) var droppedFrameCount: UInt64 = 0

        public var currentTargetBitrateBps: Int? {
            rateController?.currentBitrateBps
        }

        public var currentWindowIdentity: WindowIdentity? {
            activeWindowIdentity
        }

        public init(
            captureSource: any DisplayCaptureSource = ScreenCaptureKitSource(),
            encoderFactory: @escaping EncoderFactory = { config throws(CaptureError) in
                try VideoToolboxEncoder(configuration: config)
            }
        ) {
            self.captureSource = captureSource
            self.encoderFactory = encoderFactory
        }

        public func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            try await captureSource.listDisplays()
        }

        public func start(
            ownerID: UUID? = nil,
            streamID: UUID = UUID(),
            displayID: UInt32?,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            surfaceRevision: UInt64 = 1,
            onInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)? = nil,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> DisplayDescriptor {
            captureEpoch &+= 1
            let startedEpoch = captureEpoch
            lastInactiveReason = nil
            let previous = detachActiveResources()
            activeOwnerID = ownerID
            if let previousStreamID = previous.streamID {
                await captureSource.stopCapture(streamID: previousStreamID)
            }
            await previous.encoder?.invalidate()
            guard captureEpoch == startedEpoch else {
                if isOwnerUserStopped(ownerID: ownerID) {
                    throw .userStopped
                }
                throw .encoderInvalidated
            }

            let displays = try await captureSource.listDisplays()
            guard captureEpoch == startedEpoch else {
                if isOwnerUserStopped(ownerID: ownerID) {
                    throw .userStopped
                }
                throw .encoderInvalidated
            }
            let selected = try Self.selectDisplay(displayID, from: displays)
            let controller = AdaptiveRateController(profile: profile)
            let config = try VideoEncoderConfiguration(
                codec: codec,
                width: Int(selected.width),
                height: Int(selected.height),
                targetBitrateBps: controller.currentBitrateBps,
                targetFPS: controller.currentFPS
            )
            let newEncoder = try encoderFactory(config)
            installActivePipeline(ActivePipelineSetup(
                ownerID: ownerID,
                streamID: streamID,
                encoder: newEncoder,
                controller: controller,
                codec: codec,
                profile: profile,
                surfaceRevision: surfaceRevision,
                display: selected,
                windowIdentity: nil,
                handler: onEncodedPacket
            ))
            isCapturing = true
            try await launchDisplayStream(DisplayStreamLaunch(
                startedEpoch: startedEpoch,
                ownerID: ownerID,
                streamID: streamID,
                displayID: selected.id,
                config: config,
                encoder: newEncoder,
                onInactive: onInactive
            ))
            return selected
        }

        public func selectDisplay(
            _ displayID: UInt32,
            ownerID: UUID? = nil
        ) async throws(CaptureError) -> DisplayDescriptor {
            if let ownerID, activeOwnerID != ownerID {
                throw .encoderInvalidated
            }
            guard let handler = packetHandler else { throw .streamFailed("capture is not active") }
            return try await start(
                ownerID: activeOwnerID,
                displayID: displayID,
                codec: currentCodec,
                profile: currentProfile,
                surfaceRevision: activeSurfaceRevision,
                onEncodedPacket: handler
            )
        }

        @discardableResult
        public func requestKeyframe(ownerID: UUID? = nil) async -> KeyframeRequestOutcome {
            if isCapturing,
               ownerID == nil || activeOwnerID == ownerID,
               let activeEncoder = encoder {
                let expectedEpoch = captureEpoch
                pendingForceKeyframe = true
                await activeEncoder.requestNextKeyframe()
                if captureEpoch == expectedEpoch, isCapturing {
                    return .requested
                }
            }
            if let last = lastInactiveReason,
               ownerID == nil || last.ownerID == ownerID,
               last.reason == .userStopped {
                return .inactiveUserStopped
            }
            return .inactiveSystem
        }

        @discardableResult
        public func reportCongestion(_ snapshot: CongestionSnapshot) async -> BitrateDecision {
            if let ownerID = activeOwnerID,
               let applied = await reportCongestion(snapshot, ownerID: ownerID) {
                return applied
            }
            if activeOwnerID == nil,
               let applied = await applyCongestionUpdate(snapshot, requiredOwnerID: nil) {
                return applied
            }
            let fallback = rateController ?? AdaptiveRateController(profile: currentProfile)
            return BitrateDecision(
                targetBitrateBps: fallback.currentBitrateBps,
                targetFPS: fallback.currentFPS,
                frameAction: .send
            )
        }

        @discardableResult
        public func reportCongestion(_ snapshot: CongestionSnapshot, ownerID: UUID) async -> BitrateDecision? {
            await applyCongestionUpdate(snapshot, requiredOwnerID: ownerID)
        }

        public func stop(ownerID: UUID? = nil, streamID: UUID? = nil) async {
            if let ownerID, activeOwnerID != ownerID {
                return
            }
            if let streamID, activeStreamID != streamID {
                return
            }
            captureEpoch &+= 1
            lastInactiveReason = nil
            let previous = detachActiveResources()
            if ownerID == nil {
                await captureSource.stopCapture(streamID: nil)
            } else if let streamID = previous.streamID {
                await captureSource.stopCapture(streamID: streamID)
            }
            await previous.encoder?.invalidate()
        }

        func installActivePipeline(_ setup: ActivePipelineSetup) {
            activeOwnerID = setup.ownerID
            activeStreamID = setup.streamID
            encoder = setup.encoder
            rateController = setup.controller
            packetHandler = setup.handler
            currentCodec = setup.codec
            currentProfile = setup.profile
            activeSurfaceRevision = max(1, setup.surfaceRevision)
            activeDisplay = setup.display
            activeWindowIdentity = setup.windowIdentity
            lastWindowGeometry = nil
            isUpdatingWindowGeometry = false
            dropUntilKeyframe = false
            pendingForceKeyframe = true
            isEncodingFrame = false
        }

        func detachActiveResources() -> (streamID: UUID?, encoder: (any VideoFrameEncoder)?) {
            isCapturing = false
            isEncodingFrame = false
            dropUntilKeyframe = false
            activeDisplay = nil
            activeWindowIdentity = nil
            lastWindowGeometry = nil
            isUpdatingWindowGeometry = false
            packetHandler = nil
            rateController = nil
            activeOwnerID = nil
            let currentStreamID = activeStreamID
            activeStreamID = nil
            let currentEncoder = encoder
            encoder = nil
            return (currentStreamID, currentEncoder)
        }

        func cleanupAfterStartFailure(
            epoch: UInt64,
            streamID: UUID,
            encoder failedEncoder: any VideoFrameEncoder
        ) async {
            if captureEpoch == epoch {
                _ = detachActiveResources()
            }
            await captureSource.stopCapture(streamID: streamID)
            await failedEncoder.invalidate()
        }

        static func selectDisplay(
            _ displayID: UInt32?,
            from displays: [DisplayDescriptor]
        ) throws(CaptureError) -> DisplayDescriptor {
            guard !displays.isEmpty else { throw .noDisplaysAvailable }
            if let displayID {
                guard let match = displays.first(where: { $0.id == displayID }) else {
                    throw .displayNotFound(displayID)
                }
                return match
            }
            return displays[0]
        }
    }

    extension CaptureSessionCoordinator {
        func launchDisplayStream(_ launch: DisplayStreamLaunch) async throws(CaptureError) {
            let reportedReason = Mutex<DisplayStreamInactiveReason?>(nil)
            do throws(CaptureError) {
                try await captureSource.startCapture(
                    streamID: launch.streamID,
                    displayID: launch.displayID,
                    configuration: launch.config,
                    onFrame: { [weak self] buffer, timestampUs in
                        Task {
                            await self?.handleCapturedFrame(
                                buffer,
                                timestampUs: timestampUs,
                                epoch: launch.startedEpoch
                            )
                        }
                    },
                    onInactive: { [weak self] reason in
                        reportedReason.withLock { $0 = reason }
                        Task {
                            await self?.handleDisplayInactive(
                                epoch: launch.startedEpoch,
                                ownerID: launch.ownerID,
                                streamID: launch.streamID,
                                reason: reason,
                                onInactive: launch.onInactive
                            )
                        }
                    }
                )
            } catch {
                try await abortDisplayStart(launch, reportedReason: reportedReason.withLock { $0 }, fallback: error)
            }
            let reported = reportedReason.withLock { $0 }
            let userStopped = reported == .userStopped
                || isStreamUserStopped(ownerID: launch.ownerID, streamID: launch.streamID)
            guard captureEpoch == launch.startedEpoch, !userStopped else {
                try await abortDisplayStart(launch, reportedReason: reported, fallback: .encoderInvalidated)
            }
        }

        private func abortDisplayStart(
            _ launch: DisplayStreamLaunch,
            reportedReason: DisplayStreamInactiveReason?,
            fallback: CaptureError
        ) async throws(CaptureError) -> Never {
            let resolved = resolveStartFailureError(
                epoch: launch.startedEpoch,
                ownerID: launch.ownerID,
                streamID: launch.streamID,
                reportedReason: reportedReason,
                fallbackError: fallback
            )
            await cleanupAfterStartFailure(
                epoch: launch.startedEpoch,
                streamID: launch.streamID,
                encoder: launch.encoder
            )
            throw resolved
        }

        func isStreamUserStopped(ownerID: UUID?, streamID: UUID) -> Bool {
            lastInactiveReason
                .map { $0.ownerID == ownerID && $0.streamID == streamID && $0.reason == .userStopped } ?? false
        }

        func isOwnerUserStopped(ownerID: UUID?) -> Bool {
            lastInactiveReason.map { $0.ownerID == ownerID && $0.reason == .userStopped } ?? false
        }

        func resolveStartFailureError(
            epoch: UInt64,
            ownerID: UUID?,
            streamID: UUID,
            reportedReason: DisplayStreamInactiveReason?,
            fallbackError: CaptureError
        ) -> CaptureError {
            if fallbackError == .userStopped
                || reportedReason == .userStopped
                || isStreamUserStopped(ownerID: ownerID, streamID: streamID) {
                if captureEpoch == epoch {
                    lastInactiveReason = InactiveStreamRecord(
                        ownerID: ownerID,
                        streamID: streamID,
                        reason: .userStopped
                    )
                }
                return .userStopped
            }
            return fallbackError
        }

        private func handleDisplayInactive(
            epoch: UInt64,
            ownerID: UUID?,
            streamID: UUID,
            reason: DisplayStreamInactiveReason,
            onInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)?
        ) async {
            guard isCapturing, captureEpoch == epoch, activeOwnerID == ownerID,
                  activeStreamID == streamID else { return }
            captureEpoch &+= 1
            let previous = detachActiveResources()
            lastInactiveReason = InactiveStreamRecord(ownerID: ownerID, streamID: streamID, reason: reason)
            await captureSource.stopCapture(streamID: streamID)
            await previous.encoder?.invalidate()
            if let ownerID, let onInactive {
                await onInactive(ownerID, streamID, reason)
            }
        }

        func applyCongestionUpdate(
            _ snapshot: CongestionSnapshot,
            requiredOwnerID: UUID?
        ) async -> BitrateDecision? {
            guard isCapturing,
                  requiredOwnerID == nil || activeOwnerID == requiredOwnerID,
                  var candidate = rateController,
                  let activeEncoder = encoder
            else { return nil }
            let startedEpoch = captureEpoch
            let decision = candidate.evaluate(snapshot)
            do {
                try await activeEncoder.updateRate(bitrateBps: decision.targetBitrateBps, fps: decision.targetFPS)
            } catch {
                return nil
            }
            guard isCapturing,
                  captureEpoch == startedEpoch,
                  requiredOwnerID == nil || activeOwnerID == requiredOwnerID
            else { return nil }
            rateController = candidate
            switch decision.frameAction {
            case .dropDeltaAndWaitForKeyframe:
                dropUntilKeyframe = true
            case .forceKeyframe:
                pendingForceKeyframe = true
                await activeEncoder.requestNextKeyframe()
                guard isCapturing,
                      captureEpoch == startedEpoch,
                      requiredOwnerID == nil || activeOwnerID == requiredOwnerID
                else { return nil }
            case .send:
                if !pendingForceKeyframe {
                    dropUntilKeyframe = false
                }
            }
            return decision
        }

        func handleCapturedFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, epoch: UInt64) async {
            guard isCapturing, captureEpoch == epoch,
                  let activeEncoder = encoder, let handler = packetHandler
            else { return }
            if isEncodingFrame || (dropUntilKeyframe && !pendingForceKeyframe) {
                droppedFrameCount &+= 1
                return
            }
            isEncodingFrame = true
            let shouldForceKeyframe = pendingForceKeyframe
            pendingForceKeyframe = false
            let frameSurfaceRevision = activeSurfaceRevision
            defer {
                if captureEpoch == epoch {
                    isEncodingFrame = false
                }
            }
            guard let rawPacket = try? await activeEncoder.encodeFrame(
                pixelBuffer: buffer,
                presentationTimestampUs: timestampUs,
                forceKeyframe: shouldForceKeyframe
            ) else {
                if shouldForceKeyframe, captureEpoch == epoch {
                    pendingForceKeyframe = true
                }
                droppedFrameCount &+= 1
                return
            }
            guard isCapturing, captureEpoch == epoch,
                  let packet = tagPacketRevision(rawPacket, revision: frameSurfaceRevision)
            else {
                droppedFrameCount &+= 1
                return
            }
            if packet.isKeyframe {
                dropUntilKeyframe = false
            }
            await handler(packet)
            guard isCapturing, captureEpoch == epoch else { return }
            encodedFrameCount &+= 1
        }

        private func tagPacketRevision(_ packet: VideoFramePacket, revision: UInt64) -> VideoFramePacket? {
            if packet.surfaceRevision == revision {
                return packet
            }
            return try? VideoFramePacket(
                surfaceRevision: revision,
                sequence: packet.sequence,
                timestampUs: packet.timestampUs,
                codec: packet.codec,
                isKeyframe: packet.isKeyframe,
                width: packet.width,
                height: packet.height,
                payload: packet.payload
            )
        }
    }
#endif
