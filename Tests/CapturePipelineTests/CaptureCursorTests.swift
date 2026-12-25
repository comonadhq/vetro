#if os(macOS)
    import CoreProtocol
    import CoreVideo
    import Foundation
    import RateControl
    import ScreenCaptureKit
    import Synchronization
    import Testing
    @testable import CapturePipeline

    @Suite("The Mac Cursor in the Picture", .timeLimit(.minutes(1)))
    struct CaptureCursorTests {
        @Test("Only the cursor changes in the stream configuration [control:capture-cursor-config]")
        func configurationCarriesTheChoice() throws {
            let shown = try VideoEncoderConfiguration(
                codec: .hevc,
                width: 640,
                height: 360,
                targetBitrateBps: 2_000_000,
                targetFPS: 30
            )
            let withCursor = ScreenCaptureKitSource.makeStreamConfiguration(shown)
            let without = ScreenCaptureKitSource.makeStreamConfiguration(shown.showingCursor(false))

            #expect([withCursor.showsCursor, without.showsCursor] == [true, false])
            #expect(withCursor.width == without.width)
            #expect(withCursor.height == without.height)
            #expect(withCursor.queueDepth == without.queueDepth)
            #expect(withCursor.pixelFormat == without.pixelFormat)
        }

        @Test("A choice changes the running picture with no new start [control:capture-cursor-live]")
        func choiceChangesTheRunningPicture() async throws {
            let rig = CursorRig()
            let streamID = try await rig.start()

            await rig.choose(isShown: false)
            try await waitUntil { await rig.source.updates.count == 1 }
            await rig.choose(isShown: false)
            await rig.settle()

            #expect(await rig.source.starts == [true])
            #expect(await rig.source.updates == [CursorUpdate(streamID: streamID, showsCursor: false)])
            #expect(await rig.coordinator.activeSurfaceRevision == 1)
        }

        @Test("Each next picture keeps the choice [control:capture-cursor-next-start]")
        func nextStartsKeepTheChoice() async throws {
            let rig = CursorRig()
            await rig.choose(isShown: false)
            _ = try await rig.start()
            _ = try await rig.start(displayID: 2)
            await rig.coordinator.stop(ownerID: rig.ownerID)
            _ = try await rig.start()
            await rig.source.endLastStream()
            try await waitUntil { await rig.coordinator.activeStreamID == nil }
            _ = try await rig.start()

            #expect(await rig.source.starts == [false, false, false, false])
            #expect(await rig.source.updates.isEmpty)
        }

        @Test("A choice during a start reaches that picture [control:capture-cursor-during-start]")
        func choiceDuringAStartArrives() async throws {
            let rig = CursorRig()
            await rig.source.startGate.close()
            let start = Task { try await rig.start() }
            await rig.source.startGate.waitUntilEntered()
            await rig.choose(isShown: false)
            await rig.settle()
            let duringTheStart = await rig.source.updates.count
            await rig.source.startGate.open()
            let streamID = try await start.value
            try await waitUntil { await rig.source.updates.count == 1 }

            #expect(duringTheStart == 0)
            #expect(await rig.source.starts == [true])
            #expect(await rig.source.updates == [CursorUpdate(streamID: streamID, showsCursor: false)])
        }

        @Test("The last of many choices wins, one change at a time [control:capture-cursor-latest]")
        func lastChoiceWins() async throws {
            let rig = CursorRig()
            _ = try await rig.start()
            await rig.source.updateGate.close()
            await rig.choose(isShown: false)
            await rig.source.updateGate.waitUntilEntered()
            for isShown in [true, false, true] {
                await rig.choose(isShown: isShown)
            }
            await rig.settle()
            let duringTheFirst = await rig.source.updates.count
            await rig.source.updateGate.open()
            try await waitUntil { await rig.source.updates.count == 2 }
            await rig.settle()

            #expect(duringTheFirst == 1)
            #expect(await rig.source.updates.map(\.showsCursor) == [false, true])
        }

        @Test("A refused change keeps the picture and comes with the next start [control:capture-cursor-refused]")
        func refusedChangeKeepsThePicture() async throws {
            let rig = CursorRig()
            _ = try await rig.start()
            await rig.source.refuseNextUpdate()
            await rig.choose(isShown: false)
            try await waitUntil { rig.failures.withLock { $0.count } == 1 }
            await rig.settle()
            let updates = await rig.source.updates.count
            let isCapturing = await rig.coordinator.isCapturing
            _ = try await rig.start()

            #expect(updates == 1)
            #expect(isCapturing)
            #expect(rig.failures.withLock { $0 } == [.streamFailed("refused")])
            #expect(await rig.source.starts == [true, false])
        }

        @Test("A change that hangs blocks neither the caller nor the next picture [control:capture-cursor-held]")
        func hangingChangeBlocksNothing() async throws {
            let rig = CursorRig()
            _ = try await rig.start()
            await rig.source.updateGate.close()
            await rig.choose(isShown: false)
            await rig.source.updateGate.waitUntilEntered()
            let next = try await rig.start()
            await rig.source.updateGate.passNewCalls()
            await rig.choose(isShown: true)
            try await waitUntil { await rig.source.updates.count == 2 }

            #expect(await rig.source.starts == [true, false])
            #expect(await rig.source.updates.last == CursorUpdate(streamID: next, showsCursor: true))
            await rig.source.updateGate.open()
        }
    }

    private struct CursorUpdate: Equatable, Sendable {
        let streamID: UUID
        let showsCursor: Bool
    }

    private final class CursorRig: Sendable {
        let source = CursorCaptureSource()
        let coordinator: CaptureSessionCoordinator
        let ownerID = UUID()
        let failures = Mutex<[CaptureError]>([])

        init() {
            coordinator = CaptureSessionCoordinator(captureSource: source) { _ in IdleEncoder() }
        }

        func start(displayID: UInt32 = 1) async throws -> UUID {
            let streamID = UUID()
            _ = try await coordinator.start(ownerID: ownerID, streamID: streamID, displayID: displayID) { _ in }
            return streamID
        }

        func choose(isShown: Bool) async {
            await coordinator.setShowsCursor(isShown) { [weak self] error in
                self?.failures.withLock { $0.append(error) }
            }
        }

        func settle() async {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private struct IdleEncoder: VideoFrameEncoder {
        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs _: UInt64,
            forceKeyframe _: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            throw .encoderInvalidated
        }

        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func requestNextKeyframe() async {}
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool { false }
        func invalidate() async {}
    }

    private actor CursorGate {
        private var holdsNewCalls = false
        private var held: [CheckedContinuation<Void, Never>] = []
        private var entered: CheckedContinuation<Void, Never>?

        func close() { holdsNewCalls = true }
        func passNewCalls() { holdsNewCalls = false }

        func open() {
            holdsNewCalls = false
            held.forEach { $0.resume() }
            held = []
        }

        func waitUntilEntered() async {
            if held.isEmpty {
                await withCheckedContinuation { entered = $0 }
            }
        }

        func pass() async {
            guard holdsNewCalls else {
                return
            }
            await withCheckedContinuation { continuation in
                held.append(continuation)
                entered?.resume()
                entered = nil
            }
        }
    }

    private actor CursorCaptureSource: DisplayCaptureSource {
        let startGate = CursorGate()
        let updateGate = CursorGate()
        private(set) var starts: [Bool] = []
        private(set) var updates: [CursorUpdate] = []
        private var isRefusing = false
        private var onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?

        func refuseNextUpdate() { isRefusing = true }
        func endLastStream() { onInactive?(.systemInactive) }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            [1, 2].map { DisplayDescriptor(id: $0, name: "Display", width: 640, height: 360, scaleFactor: 2) }
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            starts.append(configuration.showsCursor)
            await startGate.pass()
        }

        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            self.onInactive = onInactive
            try await startCapture(
                streamID: streamID,
                displayID: displayID,
                configuration: configuration,
                onFrame: onFrame
            )
        }

        func updateCapture(streamID: UUID, configuration: VideoEncoderConfiguration) async throws(CaptureError) {
            updates.append(CursorUpdate(streamID: streamID, showsCursor: configuration.showsCursor))
            if isRefusing {
                isRefusing = false
                throw .streamFailed("refused")
            }
            await updateGate.pass()
        }

        func stopCapture(streamID _: UUID?) async {}
    }
#endif
