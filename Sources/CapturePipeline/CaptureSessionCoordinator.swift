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
        public typealias SurfaceEndHandler = @Sendable (_ ownerID: UUID, _ lastRevision: UInt64) async -> Void

        let captureSource: any DisplayCaptureSource
        let hiddenProcess: HiddenProcess
        let encoderFactory: EncoderFactory
        let monotonicClockNs: @Sendable () -> UInt64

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
        var latestFrame: LatestCapturedFrame?
        var lastEncodedTimestampUs: UInt64 = 0
        var newestCaptureTimestampUs: UInt64 = 0
        var frameFence = DisplayFrameFence.open
        var freshFrameWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
        var pipelineLatency = PipelineLatencyTracker()
        var heldWindowFrame: WindowFrameEvent?
        var lastInactiveReason: InactiveStreamRecord?
        var surfaceEndHandler: SurfaceEndHandler?
        var showsCursor = true
        var runningConfiguration: VideoEncoderConfiguration?
        var updatedStreamID: UUID?
        var hideError: CaptureError?
        var hideWaiters: [CheckedContinuation<Void, Never>] = []
        var onCursorUpdateFailure: (@Sendable (CaptureError) async -> Void)?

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

        public var currentFrameFence: DisplayFrameFence {
            frameFence
        }

        public var pipelineLatencySnapshot: PipelineLatencySnapshot {
            pipelineLatency.snapshot()
        }

        public init(
            captureSource: any DisplayCaptureSource = ScreenCaptureKitSource(),
            hiddenProcess: HiddenProcess = HiddenProcess(),
            encoderFactory: @escaping EncoderFactory = { config throws(CaptureError) in
                try VideoToolboxEncoder(configuration: config)
            },
            monotonicClockNs: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
        ) {
            self.captureSource = captureSource
            self.hiddenProcess = hiddenProcess
            self.encoderFactory = encoderFactory
            self.monotonicClockNs = monotonicClockNs
        }

        public func advanceFrameFence(toTimestampUs timestampUs: UInt64? = nil) {
            frameFence.advance(to: max(timestampUs ?? 0, newestCaptureTimestampUs))
        }

        public func setSurfaceEndHandler(_ handler: @escaping SurfaceEndHandler) {
            surfaceEndHandler = handler
        }

        public func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            try await captureSource.listDisplays()
        }

        public func start(
            ownerID: UUID? = nil,
            streamID: UUID = UUID(),
            displayID: UInt32?,
            usesRealPixels: Bool = false,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            surfaceRevision: UInt64 = 1,
            onInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)? = nil,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> DisplayDescriptor {
            captureEpoch &+= 1
            let startedEpoch = captureEpoch
            lastInactiveReason = nil
            let previous = await detachActiveResources(nextOwnerID: ownerID)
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
            let pixelsPerPoint = usesRealPixels ? Int(selected.scaleFactor) : 1
            let config = try VideoEncoderConfiguration(
                codec: codec,
                width: Int(selected.width) * pixelsPerPoint,
                height: Int(selected.height) * pixelsPerPoint,
                targetBitrateBps: controller.currentBitrateBps,
                targetFPS: controller.currentFPS
            ).showingCursor(showsCursor).hiding(hiddenProcess.processID)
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

        @discardableResult
        public func requestKeyframe(ownerID: UUID? = nil) async -> KeyframeRequestOutcome {
            if isCapturing,
               ownerID == nil || activeOwnerID == ownerID,
               let activeEncoder = encoder {
                let expectedEpoch = captureEpoch
                pendingForceKeyframe = true
                await activeEncoder.requestNextKeyframe()
                if captureEpoch == expectedEpoch, isCapturing {
                    Task { await sendLatestFrame(epoch: expectedEpoch) }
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
            let previous = await detachActiveResources()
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
            latestFrame = nil
            lastEncodedTimestampUs = 0
            newestCaptureTimestampUs = 0
            frameFence = .open
            pipelineLatency.reset()
            wakeFreshFrameWaiters()
            heldWindowFrame = nil
            dropUntilKeyframe = false
            pendingForceKeyframe = true
            isEncodingFrame = false
        }

        func detachActiveResources(
            nextOwnerID: UUID? = nil
        ) async -> (streamID: UUID?, encoder: (any VideoFrameEncoder)?) {
            isCapturing = false
            isEncodingFrame = false
            dropUntilKeyframe = false
            activeDisplay = nil
            activeWindowIdentity = nil
            lastWindowGeometry = nil
            isUpdatingWindowGeometry = false
            latestFrame = nil
            frameFence = .open
            heldWindowFrame = nil
            packetHandler = nil
            rateController = nil
            runningConfiguration = nil
            let endedOwnerID = activeOwnerID
            activeOwnerID = nextOwnerID
            let currentStreamID = activeStreamID
            activeStreamID = nil
            wakeHideWaiters()
            wakeFreshFrameWaiters()
            let currentEncoder = encoder
            encoder = nil
            if currentStreamID != nil, let endedOwnerID {
                await surfaceEndHandler?(endedOwnerID, activeSurfaceRevision)
            }
            return (currentStreamID, currentEncoder)
        }

        func cleanupAfterStartFailure(
            epoch: UInt64,
            streamID: UUID,
            encoder failedEncoder: any VideoFrameEncoder
        ) async {
            if captureEpoch == epoch {
                _ = await detachActiveResources()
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
            captureDidStart(streamID: launch.streamID, configuration: launch.config)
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
            guard isCapturing, captureEpoch == epoch, activeOwnerID == ownerID, activeStreamID == streamID else {
                if reason == .userStopped, let ownerID {
                    await onInactive?(ownerID, streamID, reason)
                }
                return
            }
            captureEpoch &+= 1
            lastInactiveReason = InactiveStreamRecord(ownerID: ownerID, streamID: streamID, reason: reason)
            let previous = await detachActiveResources()
            if reason == .userStopped, let ownerID, let onInactive {
                await onInactive(ownerID, streamID, reason)
            }
            await captureSource.stopCapture(streamID: streamID)
            await previous.encoder?.invalidate()
            if reason != .userStopped, let ownerID, let onInactive {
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
            if latestFrame?.isSent == false || snapshot.hasUnrecoveredGap {
                Task { await sendLatestFrame(epoch: startedEpoch) }
            }
            return decision
        }
    }
#endif
