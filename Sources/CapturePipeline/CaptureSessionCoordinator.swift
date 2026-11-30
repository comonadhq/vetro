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
            displayID: UInt32?,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> DisplayDescriptor {
            await stop()
            let displays = try await captureSource.listDisplays()
            guard !displays.isEmpty else {
                throw .noDisplaysAvailable
            }
            let selected: DisplayDescriptor
            if let displayID {
                guard let match = displays.first(where: { $0.id == displayID }) else {
                    throw .displayNotFound(displayID)
                }
                selected = match
            } else {
                selected = displays[0]
            }

            let controller = AdaptiveRateController(profile: profile)
            let config = try VideoEncoderConfiguration(
                codec: codec,
                width: Int(selected.width),
                height: Int(selected.height),
                targetBitrateBps: controller.currentBitrateBps,
                targetFPS: controller.currentFPS
            )
            let newEncoder = try encoderFactory(config)

            captureEpoch &+= 1
            let startedEpoch = captureEpoch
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
                    displayID: selected.id,
                    configuration: config,
                    onFrame: { [weak self] buffer, timestampUs in
                        Task {
                            await self?.handleCapturedFrame(buffer, timestampUs: timestampUs, epoch: startedEpoch)
                        }
                    }
                )
            } catch {
                await cleanupAfterStartFailure(epoch: startedEpoch, encoder: newEncoder)
                throw error
            }
            guard captureEpoch == startedEpoch else {
                await captureSource.stopCapture()
                await newEncoder.invalidate()
                throw .encoderInvalidated
            }
            isCapturing = true
            return selected
        }

        public func selectDisplay(_ displayID: UInt32) async throws(CaptureError) -> DisplayDescriptor {
            guard let handler = packetHandler else {
                throw .streamFailed("capture is not active")
            }
            return try await start(
                displayID: displayID,
                codec: currentCodec,
                profile: currentProfile,
                onEncodedPacket: handler
            )
        }

        public func requestKeyframe() async {
            pendingForceKeyframe = true
            await encoder?.requestNextKeyframe()
        }

        @discardableResult
        public func reportCongestion(_ snapshot: CongestionSnapshot) async -> BitrateDecision {
            guard var controller = rateController else {
                let fallback = AdaptiveRateController(profile: currentProfile)
                return BitrateDecision(
                    targetBitrateBps: fallback.currentBitrateBps,
                    targetFPS: fallback.currentFPS,
                    frameAction: .send
                )
            }
            let decision = controller.evaluate(snapshot)
            rateController = controller
            switch decision.frameAction {
            case .dropDeltaAndWaitForKeyframe:
                dropUntilKeyframe = true
            case .forceKeyframe:
                dropUntilKeyframe = false
                pendingForceKeyframe = true
                await encoder?.requestNextKeyframe()
            case .send:
                dropUntilKeyframe = false
            }
            try? await encoder?.updateRate(bitrateBps: decision.targetBitrateBps, fps: decision.targetFPS)
            return decision
        }

        public func stop() async {
            captureEpoch &+= 1
            isCapturing = false
            isEncodingFrame = false
            dropUntilKeyframe = false
            activeDisplay = nil
            packetHandler = nil
            rateController = nil
            let currentEncoder = encoder
            encoder = nil
            await captureSource.stopCapture()
            await currentEncoder?.invalidate()
        }

        private func cleanupAfterStartFailure(epoch: UInt64, encoder failedEncoder: any VideoFrameEncoder) async {
            if captureEpoch == epoch {
                isCapturing = false
                activeDisplay = nil
                packetHandler = nil
                rateController = nil
                encoder = nil
            }
            await failedEncoder.invalidate()
        }

        private func handleCapturedFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, epoch: UInt64) async {
            guard isCapturing,
                  captureEpoch == epoch,
                  let activeEncoder = encoder,
                  let handler = packetHandler
            else {
                return
            }
            if dropUntilKeyframe || isEncodingFrame {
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
                droppedFrameCount &+= 1
                return
            }
            guard isCapturing, captureEpoch == epoch else {
                return
            }
            encodedFrameCount &+= 1
            await handler(packet)
        }
    }
#endif
