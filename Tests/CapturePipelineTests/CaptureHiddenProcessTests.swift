#if os(macOS)
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import CapturePipeline

    @Suite("A Process that the Picture Leaves Out", .timeLimit(.minutes(1)))
    struct CaptureHiddenProcessTests {
        private static let helper: Int32 = 501

        @Test("The answer comes only after the running picture changed [control:capture-hide-running]")
        func answerComesAfterTheChange() async throws {
            let rig = RunningPictureRig()
            let streamID = try await rig.start()
            await rig.source.updateGate.close()
            let isDone = Mutex(false)
            let hide = Task {
                try await rig.coordinator.hide(Self.helper)
                isDone.withLock { $0 = true }
            }
            await rig.source.updateGate.waitUntilEntered()
            await rig.letOthersRun()
            let wasDoneBefore = isDone.withLock { $0 }
            await rig.source.updateGate.open()
            try await hide.value

            #expect(!wasDoneBefore)
            #expect(await rig.source.updates.map(\.hiddenProcessID) == [Self.helper])
            #expect(await rig.source.updatedStreams == [streamID])
            #expect(await rig.source.starts.count == 1)
        }

        @Test("During a start, the answer waits for the start and its change [control:capture-hide-start]")
        func answerWaitsForAStart() async throws {
            let rig = RunningPictureRig()
            await rig.source.startGate.close()
            let start = Task { try await rig.start() }
            await rig.source.startGate.waitUntilEntered()
            let isDone = Mutex(false)
            let hide = Task {
                try await rig.coordinator.hide(Self.helper)
                isDone.withLock { $0 = true }
            }
            try await waitUntil(timeout: .seconds(20)) { rig.hiddenProcess.processID == Self.helper }
            await rig.letOthersRun()
            let wasDoneBefore = isDone.withLock { $0 }
            await rig.source.startGate.open()
            _ = try await start.value
            try await hide.value

            #expect(!wasDoneBefore)
            #expect(await rig.source.starts.map(\.hiddenProcessID) == [nil])
            #expect(await rig.source.updates.map(\.hiddenProcessID) == [Self.helper])
        }

        @Test("Each next picture leaves the process out until it is gone [control:capture-hide-next]")
        func nextPicturesLeaveItOut() async throws {
            let rig = RunningPictureRig()
            try await rig.coordinator.hide(Self.helper)
            _ = try await rig.start()
            _ = try await rig.start(displayID: 2)
            await rig.coordinator.stop(ownerID: rig.ownerID)
            _ = try await rig.start()
            await rig.source.endLastStream()
            try await waitUntil(timeout: .seconds(20)) { await rig.coordinator.activeStreamID == nil }
            _ = try await rig.start()
            await rig.coordinator.hideNothing()
            try await waitUntil(timeout: .seconds(20)) { await rig.source.updates.count == 1 }
            _ = try await rig.start()

            #expect(await rig.source.starts.map(\.hiddenProcessID) == Array(repeating: Self.helper, count: 4) + [nil])
            #expect(await rig.source.updates.map(\.hiddenProcessID) == [nil])
        }

        @Test("A refused change gives an error, and the picture continues [control:capture-hide-refused]")
        func refusedChangeGivesAnError() async throws {
            let rig = RunningPictureRig()
            _ = try await rig.start()
            await rig.source.refuseNextUpdate()

            await #expect(throws: CaptureError.streamFailed("refused")) {
                try await rig.coordinator.hide(Self.helper)
            }
            await rig.coordinator.hideNothing()
            await rig.letOthersRun()

            #expect(await rig.coordinator.isCapturing)
            #expect(await rig.source.updates.count == 1)
            #expect(rig.failures.withLock { $0.isEmpty })
        }

        @Test("A refused cursor change does not stop the other change [control:capture-hide-after-cursor]")
        func refusedCursorDoesNotStopIt() async throws {
            let rig = RunningPictureRig()
            _ = try await rig.start()
            await rig.source.refuseNextUpdate()
            await rig.source.updateGate.close()
            await rig.choose(isShown: false)
            await rig.source.updateGate.waitUntilEntered()
            let hide = Task { try await rig.coordinator.hide(Self.helper) }
            try await waitUntil(timeout: .seconds(20)) { rig.hiddenProcess.processID == Self.helper }
            await rig.source.updateGate.open()
            try await hide.value
            try await waitUntil(timeout: .seconds(20)) { rig.failures.withLock { !$0.isEmpty } }

            #expect(await rig.source.updates.first?.hiddenProcessID == nil)
            #expect(await rig.source.updates.dropFirst().first?.hiddenProcessID == Self.helper)
            #expect(rig.failures.withLock { $0 } == [.streamFailed("refused")])
        }

        @Test("The picture of one window needs no change, and the next display does [control:capture-hide-window]")
        func windowPictureNeedsNoChange() async throws {
            let rig = RunningPictureRig()
            try await rig.startWindow()
            try await rig.coordinator.hide(Self.helper)
            await rig.letOthersRun()
            _ = try await rig.start()

            #expect(await rig.source.windowStarts.map(\.hiddenProcessID) == [nil])
            #expect(await rig.source.updates.isEmpty)
            #expect(await rig.source.starts.map(\.hiddenProcessID) == [Self.helper])
        }

        @Test("The list of windows leaves the process out [control:capture-hide-windows]")
        func windowListLeavesItOut() async throws {
            let rig = RunningPictureRig()
            let before = try await rig.coordinator.listWindows(catalogRevision: 1)
            try await rig.coordinator.hide(Self.helper)
            let during = try await rig.coordinator.listWindows(catalogRevision: 1)

            #expect(before.map(\.descriptor.identity.ownerPID) == [500, Self.helper])
            #expect(during.map(\.descriptor.identity.ownerPID) == [500])
        }
    }
#endif
