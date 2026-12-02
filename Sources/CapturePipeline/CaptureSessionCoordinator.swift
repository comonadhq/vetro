#if os(macOS)
    import CoreProtocol
    import Foundation
    import RateControl

    public actor CaptureSessionCoordinator {
        public typealias EncoderFactory = @Sendable (VideoEncoderConfiguration) throws(CaptureError)
            -> any VideoFrameEncoder
        public typealias PacketHandler = @Sendable (VideoFramePacket) async -> Void

        private let captureSource: any DisplayCaptureSource
        private let encoderFactory: EncoderFactory

        private var captureEpoch: UInt64 = 0
        private var activeOwnerID: UUID?
        private var activeStreamID: UUID?
        private var encoder: (any VideoFrameEncoder)?
        private var rateController: AdaptiveRateController?
        private var packetHandler: PacketHandler?
        private var currentCodec: VideoCodec = .hevc
        private var currentProfile: TransportProfile = .localNetwork
        private var dropUntilKeyframe = false
        private var pendingForceKeyframe = true
        private var isEncodingFrame = false

        public private(set) var activeDisplay: DisplayDescriptor?
        public private(set) var isCapturing = false
        public private(set) var encodedFrameCount: UInt64 = 0
        public private(set) var droppedFrameCount: UInt64 = 0

        public var currentTargetBitrateBps: Int? {
            rateController?.currentBitrateBps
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
            displayID: UInt32?,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> DisplayDescriptor {
            captureEpoch &+= 1
            let startedEpoch = captureEpoch
            let streamID = UUID()
            let previous = detachActiveResources()
            activeOwnerID = ownerID
            if let previousStreamID = previous.streamID {
                await captureSource.stopCapture(streamID: previousStreamID)
            }
            await previous.encoder?.invalidate()
            guard captureEpoch == startedEpoch else {
                throw .encoderInvalidated
            }

            let displays = try await captureSource.listDisplays()
            guard captureEpoch == startedEpoch else {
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
            activeOwnerID = ownerID
            activeStreamID = streamID
            encoder = newEncoder
            rateController = controller
            packetHandler = onEncodedPacket
            currentCodec = codec
            currentProfile = profile
            activeDisplay = selected
            dropUntilKeyframe = false
            pendingForceKeyframe = true
            isEncodingFrame = false

            do throws(CaptureError) {
                try await captureSource.startCapture(
                    streamID: streamID,
                    displayID: selected.id,
                    configuration: config,
                    onFrame: { [weak self] buffer, timestampUs in
                        Task {
                            await self?.handleCapturedFrame(buffer, timestampUs: timestampUs, epoch: startedEpoch)
                        }
                    }
                )
            } catch {
                await cleanupAfterStartFailure(epoch: startedEpoch, streamID: streamID, encoder: newEncoder)
                throw error
            }
            guard captureEpoch == startedEpoch else {
                await captureSource.stopCapture(streamID: streamID)
                await newEncoder.invalidate()
                throw .encoderInvalidated
            }
            isCapturing = true
            return selected
        }

        public func selectDisplay(
            _ displayID: UInt32,
            ownerID: UUID? = nil
        ) async throws(CaptureError) -> DisplayDescriptor {
            if let ownerID, activeOwnerID != ownerID {
                throw .encoderInvalidated
            }
            guard let handler = packetHandler else {
                throw .streamFailed("capture is not active")
            }
            return try await start(
                ownerID: activeOwnerID,
                displayID: displayID,
                codec: currentCodec,
                profile: currentProfile,
                onEncodedPacket: handler
            )
        }

        public func requestKeyframe(ownerID: UUID? = nil) async {
            if let ownerID, activeOwnerID != ownerID {
                return
            }
            let expectedEpoch = captureEpoch
            guard let activeEncoder = encoder else {
                return
            }
            pendingForceKeyframe = true
            await activeEncoder.requestNextKeyframe()
            guard captureEpoch == expectedEpoch else {
                return
            }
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

        private func applyCongestionUpdate(
            _ snapshot: CongestionSnapshot,
            requiredOwnerID: UUID?
        ) async -> BitrateDecision? {
            guard isCapturing,
                  requiredOwnerID == nil || activeOwnerID == requiredOwnerID,
                  var candidate = rateController,
                  let activeEncoder = encoder
            else {
                return nil
            }
            let startedEpoch = captureEpoch
            let decision = candidate.evaluate(snapshot)
            do {
                try await activeEncoder.updateRate(
                    bitrateBps: decision.targetBitrateBps,
                    fps: decision.targetFPS
                )
            } catch {
                return nil
            }
            guard isCapturing,
                  captureEpoch == startedEpoch,
                  requiredOwnerID == nil || activeOwnerID == requiredOwnerID
            else {
                return nil
            }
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
                else {
                    return nil
                }
            case .send:
                if !pendingForceKeyframe {
                    dropUntilKeyframe = false
                }
            }
            return decision
        }

        public func stop(ownerID: UUID? = nil) async {
            if let ownerID, activeOwnerID != ownerID {
                return
            }
            captureEpoch &+= 1
            let previous = detachActiveResources()
            if ownerID == nil {
                await captureSource.stopCapture(streamID: nil)
            } else if let streamID = previous.streamID {
                await captureSource.stopCapture(streamID: streamID)
            }
            await previous.encoder?.invalidate()
        }

        private func detachActiveResources() -> (streamID: UUID?, encoder: (any VideoFrameEncoder)?) {
            isCapturing = false
            isEncodingFrame = false
            dropUntilKeyframe = false
            activeDisplay = nil
            packetHandler = nil
            rateController = nil
            activeOwnerID = nil
            let currentStreamID = activeStreamID
            activeStreamID = nil
            let currentEncoder = encoder
            encoder = nil
            return (currentStreamID, currentEncoder)
        }

        private func cleanupAfterStartFailure(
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

        private static func selectDisplay(
            _ displayID: UInt32?,
            from displays: [DisplayDescriptor]
        ) throws(CaptureError) -> DisplayDescriptor {
            guard !displays.isEmpty else {
                throw .noDisplaysAvailable
            }
            if let displayID {
                guard let match = displays.first(where: { $0.id == displayID }) else {
                    throw .displayNotFound(displayID)
                }
                return match
            }
            return displays[0]
        }

        private func handleCapturedFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, epoch: UInt64) async {
            guard isCapturing,
                  captureEpoch == epoch,
                  let activeEncoder = encoder,
                  let handler = packetHandler
            else {
                return
            }
            if isEncodingFrame || (dropUntilKeyframe && !pendingForceKeyframe) {
                droppedFrameCount &+= 1
                return
            }
            isEncodingFrame = true
            let shouldForceKeyframe = pendingForceKeyframe
            pendingForceKeyframe = false
            defer {
                if captureEpoch == epoch {
                    isEncodingFrame = false
                }
            }
            guard let packet = try? await activeEncoder.encodeFrame(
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
            guard isCapturing, captureEpoch == epoch else {
                return
            }
            if packet.isKeyframe {
                dropUntilKeyframe = false
            }
            await handler(packet)
            guard isCapturing, captureEpoch == epoch else {
                return
            }
            encodedFrameCount &+= 1
        }
    }
#endif
