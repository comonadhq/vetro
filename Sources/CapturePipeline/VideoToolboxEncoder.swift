#if os(macOS)
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation
    import Synchronization
    import VideoToolbox

    public protocol VideoFrameEncoder: Sendable {
        func encodeFrame(
            pixelBuffer: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket
        func updateRate(bitrateBps: Int, fps: Int) async throws(CaptureError)
        func requestNextKeyframe() async
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool
        func invalidate() async
    }

    private final class ManagedCompressionSession: @unchecked Sendable {
        private let lock = NSLock()
        private var session: VTCompressionSession?

        init(_ session: VTCompressionSession) {
            self.session = session
        }

        deinit {
            invalidate()
        }

        func current() -> VTCompressionSession? {
            lock.lock()
            defer { lock.unlock() }
            return session
        }

        func invalidate() {
            lock.lock()
            let existing = session
            session = nil
            lock.unlock()
            if let existing {
                VTCompressionSessionInvalidate(existing)
            }
        }
    }

    public actor VideoToolboxEncoder: VideoFrameEncoder {
        typealias PropertyWriter = @Sendable (VTCompressionSession, CFString, CFTypeRef) -> OSStatus

        public let configuration: VideoEncoderConfiguration

        private let managedSession: ManagedCompressionSession
        private let propertyWriter: PropertyWriter
        private var appliedBitrateBps: Int
        private var appliedFPS: Int
        private var nextSequence: UInt64 = 0
        private var pendingForceKeyframe = true
        private var isInvalidated = false

        public init(configuration: VideoEncoderConfiguration) throws(CaptureError) {
            try self.init(configuration: configuration) { session, key, value in
                VTSessionSetProperty(session, key: key, value: value)
            }
        }

        init(
            configuration: VideoEncoderConfiguration,
            propertyWriter: @escaping PropertyWriter
        ) throws(CaptureError) {
            self.configuration = configuration
            self.propertyWriter = propertyWriter
            appliedBitrateBps = configuration.targetBitrateBps
            appliedFPS = configuration.targetFPS
            let session = try Self.makeCompressionSession(configuration: configuration)
            managedSession = ManagedCompressionSession(session)
        }

        public func requestNextKeyframe() {
            pendingForceKeyframe = true
        }

        public func allowFrameReorderingProperty() throws(CaptureError) -> Bool {
            guard !isInvalidated, let session = managedSession.current() else {
                throw .encoderInvalidated
            }
            var rawValue: Unmanaged<CFTypeRef>?
            let status = withUnsafeMutablePointer(to: &rawValue) { pointer in
                VTSessionCopyProperty(
                    session,
                    key: kVTCompressionPropertyKey_AllowFrameReordering,
                    allocator: kCFAllocatorDefault,
                    valueOut: pointer
                )
            }
            guard status == noErr else {
                throw .encoderSetupFailed(status)
            }
            guard let unmanaged = rawValue, let flag = unmanaged.takeRetainedValue() as? Bool else {
                throw .encoderSetupFailed(kVTPropertyNotSupportedErr)
            }
            return flag
        }

        public func updateRate(bitrateBps: Int, fps: Int) throws(CaptureError) {
            guard !isInvalidated, let session = managedSession.current() else {
                throw .encoderInvalidated
            }
            guard bitrateBps >= VideoEncoderConfiguration.minBitrateBps else {
                throw .invalidBitrate(bitrateBps)
            }
            guard fps >= VideoEncoderConfiguration.minFPS, fps <= VideoEncoderConfiguration.maxFPS else {
                throw .invalidFrameRate(fps)
            }
            let previousBitrate = appliedBitrateBps
            let previousFPS = appliedFPS
            try writeProperty(
                session,
                key: kVTCompressionPropertyKey_AverageBitRate,
                value: NSNumber(value: bitrateBps)
            )
            do throws(CaptureError) {
                try writeProperty(
                    session,
                    key: kVTCompressionPropertyKey_ExpectedFrameRate,
                    value: NSNumber(value: fps)
                )
            } catch {
                restoreOrInvalidate(session, properties: [
                    (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: previousBitrate))
                ])
                throw error
            }
            let maxInterval = max(1, Int(Double(fps) * configuration.maxKeyFrameIntervalSeconds))
            do throws(CaptureError) {
                try writeProperty(
                    session,
                    key: kVTCompressionPropertyKey_MaxKeyFrameInterval,
                    value: NSNumber(value: maxInterval)
                )
            } catch {
                restoreOrInvalidate(session, properties: [
                    (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: previousFPS)),
                    (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: previousBitrate))
                ])
                throw error
            }
            appliedBitrateBps = bitrateBps
            appliedFPS = fps
        }

        private func restoreOrInvalidate(
            _ session: VTCompressionSession,
            properties: [(CFString, CFTypeRef)]
        ) {
            for (key, value) in properties where propertyWriter(session, key, value) != noErr {
                invalidate()
                return
            }
        }

        private func writeProperty(
            _ session: VTCompressionSession,
            key: CFString,
            value: CFTypeRef
        ) throws(CaptureError) {
            let status = propertyWriter(session, key, value)
            guard status == noErr else {
                throw .encoderSetupFailed(status)
            }
        }

        public func encodeFrame(
            pixelBuffer: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            guard !isInvalidated, let session = managedSession.current() else {
                throw .encoderInvalidated
            }
            let shouldForceKeyframe = forceKeyframe || pendingForceKeyframe
            let encodedFrame = try await encodeViaVideoToolbox(
                session: session,
                pixelBuffer: pixelBuffer.rawValue,
                presentationTimestampUs: presentationTimestampUs,
                forceKeyframe: shouldForceKeyframe,
                codec: configuration.codec
            )
            guard !isInvalidated else {
                throw .encoderInvalidated
            }
            if encodedFrame.isKeyframe {
                pendingForceKeyframe = false
            }
            let sequence = nextSequence
            nextSequence &+= 1
            do {
                return try VideoFramePacket(
                    sequence: sequence,
                    timestampUs: presentationTimestampUs,
                    codec: configuration.codec,
                    isKeyframe: encodedFrame.isKeyframe,
                    width: UInt16(clamping: configuration.width),
                    height: UInt16(clamping: configuration.height),
                    payload: encodedFrame.payload
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        public func invalidate() {
            isInvalidated = true
            managedSession.invalidate()
        }

        private func encodeViaVideoToolbox(
            session: VTCompressionSession,
            pixelBuffer: CVPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool,
            codec: VideoCodec
        ) async throws(CaptureError) -> EncodedAnnexBFrame {
            let pts = CMTime(value: Int64(clamping: presentationTimestampUs), timescale: 1_000_000)
            let frameProperties: CFDictionary? = forceKeyframe
                ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary
                : nil
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    let resumed = Mutex(false)
                    let finish: @Sendable (Result<EncodedAnnexBFrame, CaptureError>) -> Void = { result in
                        let shouldResume = resumed.withLock { already in
                            guard !already else {
                                return false
                            }
                            already = true
                            return true
                        }
                        guard shouldResume else {
                            return
                        }
                        switch result {
                        case let .success(frame):
                            continuation.resume(returning: frame)
                        case let .failure(error):
                            continuation.resume(throwing: error)
                        }
                    }

                    let encodeStatus = VTCompressionSessionEncodeFrame(
                        session,
                        imageBuffer: pixelBuffer,
                        presentationTimeStamp: pts,
                        duration: .invalid,
                        frameProperties: frameProperties,
                        infoFlagsOut: nil
                    ) { status, infoFlags, sampleBuffer in
                        finish(Self.extractEncodeOutcome(
                            status: status,
                            infoFlags: infoFlags,
                            sampleBuffer: sampleBuffer,
                            codec: codec
                        ))
                    }
                    if encodeStatus != noErr {
                        finish(.failure(.encodingFailed(encodeStatus)))
                        return
                    }
                    let completeStatus = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: pts)
                    if completeStatus != noErr {
                        finish(.failure(.encodingFailed(completeStatus)))
                    } else {
                        finish(.failure(.encodingFailed(-1)))
                    }
                }
            } catch let captureError as CaptureError {
                throw captureError
            } catch {
                throw .encodingFailed(-1)
            }
        }

        private static func extractEncodeOutcome(
            status: OSStatus,
            infoFlags: VTEncodeInfoFlags,
            sampleBuffer: CMSampleBuffer?,
            codec: VideoCodec
        ) -> Result<EncodedAnnexBFrame, CaptureError> {
            guard status == noErr else {
                return .failure(.encodingFailed(status))
            }
            guard !infoFlags.contains(.frameDropped), let sampleBuffer else {
                return .failure(.encodingFailed(kVTVideoEncoderMalfunctionErr))
            }
            do {
                return try .success(AnnexBExtractor.extract(from: sampleBuffer, codec: codec))
            } catch {
                return .failure(error)
            }
        }
    }

    private extension VideoToolboxEncoder {
        static func makeCompressionSession(
            configuration: VideoEncoderConfiguration
        ) throws(CaptureError) -> VTCompressionSession {
            let codecType: CMVideoCodecType = switch configuration.codec {
            case .hevc:
                kCMVideoCodecType_HEVC
            case .h264:
                kCMVideoCodecType_H264
            }
            let specification: CFDictionary = [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanTrue
            ] as CFDictionary
            var sessionOut: VTCompressionSession?
            let createStatus = VTCompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                width: Int32(configuration.width),
                height: Int32(configuration.height),
                codecType: codecType,
                encoderSpecification: specification,
                imageBufferAttributes: nil,
                compressedDataAllocator: nil,
                outputCallback: nil,
                refcon: nil,
                compressionSessionOut: &sessionOut
            )
            guard createStatus == noErr, let session = sessionOut else {
                throw .encoderSetupFailed(createStatus)
            }
            do throws(CaptureError) {
                try configureSession(session, configuration: configuration)
            } catch {
                VTCompressionSessionInvalidate(session)
                throw error
            }
            return session
        }

        static func configureSession(
            _ session: VTCompressionSession,
            configuration: VideoEncoderConfiguration
        ) throws(CaptureError) {
            try setProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
            try setProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_AverageBitRate,
                value: NSNumber(value: configuration.targetBitrateBps)
            )
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_ExpectedFrameRate,
                value: NSNumber(value: configuration.targetFPS)
            )
            let maxInterval = max(1, Int(Double(configuration.targetFPS) * configuration.maxKeyFrameIntervalSeconds))
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_MaxKeyFrameInterval,
                value: NSNumber(value: maxInterval)
            )
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
                value: NSNumber(value: configuration.maxKeyFrameIntervalSeconds)
            )
            let profileLevel: CFString = switch configuration.codec {
            case .hevc:
                kVTProfileLevel_HEVC_Main_AutoLevel
            case .h264:
                kVTProfileLevel_H264_High_AutoLevel
            }
            try setProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: profileLevel)
            let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(session)
            guard prepareStatus == noErr else {
                throw .encoderSetupFailed(prepareStatus)
            }
        }

        static func setProperty(
            _ session: VTCompressionSession,
            key: CFString,
            value: CFTypeRef
        ) throws(CaptureError) {
            let status = VTSessionSetProperty(session, key: key, value: value)
            guard status == noErr else {
                throw .encoderSetupFailed(status)
            }
        }
    }
#endif
