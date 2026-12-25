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
            let rig = RunningPictureRig()
            let streamID = try await rig.start()

            await rig.choose(isShown: false)
            try await waitUntil { await rig.source.updates.count == 1 }
            await rig.choose(isShown: false)
            await rig.settle()

            #expect(await rig.source.starts.map(\.showsCursor) == [true])
            #expect(await rig.source.updates.map(\.showsCursor) == [false])
            #expect(await rig.source.updatedStreams == [streamID])
            #expect(await rig.coordinator.activeSurfaceRevision == 1)
        }

        @Test("Each next picture keeps the choice [control:capture-cursor-next-start]")
        func nextStartsKeepTheChoice() async throws {
            let rig = RunningPictureRig()
            await rig.choose(isShown: false)
            _ = try await rig.start()
            _ = try await rig.start(displayID: 2)
            await rig.coordinator.stop(ownerID: rig.ownerID)
            _ = try await rig.start()
            await rig.source.endLastStream()
            try await waitUntil { await rig.coordinator.activeStreamID == nil }
            _ = try await rig.start()

            #expect(await rig.source.starts.map(\.showsCursor) == [false, false, false, false])
            #expect(await rig.source.updates.isEmpty)
        }

        @Test("A choice during a start reaches that picture [control:capture-cursor-during-start]")
        func choiceDuringAStartArrives() async throws {
            let rig = RunningPictureRig()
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
            #expect(await rig.source.starts.map(\.showsCursor) == [true])
            #expect(await rig.source.updates.map(\.showsCursor) == [false])
            #expect(await rig.source.updatedStreams == [streamID])
        }

        @Test("The last of many choices wins, one change at a time [control:capture-cursor-latest]")
        func lastChoiceWins() async throws {
            let rig = RunningPictureRig()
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
            let rig = RunningPictureRig()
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
            #expect(await rig.source.starts.map(\.showsCursor) == [true, false])
        }

        @Test("A change that hangs blocks neither the caller nor the next picture [control:capture-cursor-held]")
        func hangingChangeBlocksNothing() async throws {
            let rig = RunningPictureRig()
            _ = try await rig.start()
            await rig.source.updateGate.close()
            await rig.choose(isShown: false)
            await rig.source.updateGate.waitUntilEntered()
            let next = try await rig.start()
            await rig.source.updateGate.passNewCalls()
            await rig.choose(isShown: true)
            try await waitUntil { await rig.source.updates.count == 2 }

            #expect(await rig.source.starts.map(\.showsCursor) == [true, false])
            #expect(await rig.source.updates.last?.showsCursor == true)
            #expect(await rig.source.updatedStreams.last == next)
            await rig.source.updateGate.open()
        }
    }
#endif
