#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Foundation
    import Testing
    @testable import VirtualDisplayRuntime

    private final class SingleSerialStore: VirtualDisplaySerialStoring, @unchecked Sendable {
        func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
            1
        }
    }

    private actor AlwaysOnlineDriver: VirtualDisplayDriver {
        func isAvailable() async -> Bool {
            true
        }

        func createDisplay(
            name _: String,
            mode _: RetinaDisplayMode,
            serial _: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            VirtualDisplayHandleInfo(leaseID: UUID(), displayID: 960)
        }

        func applyMode(leaseID _: UUID, mode _: RetinaDisplayMode) async -> Bool {
            true
        }

        func releaseDisplay(leaseID _: UUID) async {}

        func isDisplayOnline(_: UInt32) async -> Bool {
            true
        }
    }

    private actor ReentrancyRemovalDriver: VirtualDisplayDriver {
        private var nextDisplayID: UInt32 = 970
        private var onlineDisplays: Set<UInt32> = []
        private var onlineCheckCounts: [UInt32: Int] = [:]
        private var pauseNextCreate = false
        private var createEntered = false
        private var createResumed = false
        private var unblocked = false
        private var createEnteredCont: CheckedContinuation<Void, Never>?
        private var createResumeCont: CheckedContinuation<Void, Never>?
        private var pauseOnlineCheckID: UInt32?
        private var onlineCheckEntered = false
        private var onlineCheckResumed = false
        private var onlineCheckEnteredCont: CheckedContinuation<Void, Never>?
        private var onlineCheckResumeCont: CheckedContinuation<Void, Never>?
        private var observedCheckID: UInt32?
        private var observedCheckWaiter: CheckedContinuation<Void, Never>?

        func armCreatePause() {
            pauseNextCreate = true
            createEntered = false
            createResumed = false
        }

        func waitForCreateEntry() async {
            if unblocked {
                return
            }
            if createEntered {
                createEntered = false
                return
            }
            await withCheckedContinuation { createEnteredCont = $0 }
        }

        func resumeCreate() {
            pauseNextCreate = false
            createResumed = true
            createResumeCont?.resume()
            createResumeCont = nil
        }

        func armOnlineCheckPause(for displayID: UInt32) {
            pauseOnlineCheckID = displayID
            onlineCheckEntered = false
            onlineCheckResumed = false
        }

        func waitForOnlineCheckEntry() async {
            if unblocked {
                return
            }
            if onlineCheckEntered {
                onlineCheckEntered = false
                return
            }
            await withCheckedContinuation { onlineCheckEnteredCont = $0 }
        }

        func setDisplayOffline(_ displayID: UInt32) {
            onlineDisplays.remove(displayID)
        }

        func resumeOnlineCheck() {
            pauseOnlineCheckID = nil
            onlineCheckResumed = true
            onlineCheckResumeCont?.resume()
            onlineCheckResumeCont = nil
        }

        func unblockAll() {
            unblocked = true
            createEnteredCont?.resume()
            createEnteredCont = nil
            onlineCheckEnteredCont?.resume()
            onlineCheckEnteredCont = nil
            resumeCreate()
            resumeOnlineCheck()
            onlineDisplays.removeAll()
            observedCheckID = nil
            observedCheckWaiter?.resume()
            observedCheckWaiter = nil
        }

        func waitForOnlineCheck(of displayID: UInt32) async {
            if unblocked || onlineCheckCounts[displayID, default: 0] > 0 {
                return
            }
            observedCheckID = displayID
            await withCheckedContinuation { observedCheckWaiter = $0 }
        }

        func onlineCheckCount(for displayID: UInt32) -> Int {
            onlineCheckCounts[displayID, default: 0]
        }

        func isAvailable() async -> Bool {
            true
        }

        func createDisplay(
            name _: String,
            mode _: RetinaDisplayMode,
            serial _: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            if pauseNextCreate {
                pauseNextCreate = false
                if let waiter = createEnteredCont {
                    createEnteredCont = nil
                    waiter.resume()
                } else {
                    createEntered = true
                }
                if !unblocked, !createResumed {
                    await withCheckedContinuation { createResumeCont = $0 }
                }
            }
            nextDisplayID += 1
            let displayID = nextDisplayID
            onlineDisplays.insert(displayID)
            return VirtualDisplayHandleInfo(leaseID: UUID(), displayID: displayID)
        }

        func applyMode(leaseID _: UUID, mode _: RetinaDisplayMode) async -> Bool {
            true
        }

        func releaseDisplay(leaseID _: UUID) async {}

        func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            onlineCheckCounts[displayID, default: 0] += 1
            if observedCheckID == displayID, let waiter = observedCheckWaiter {
                observedCheckID = nil
                observedCheckWaiter = nil
                waiter.resume()
            }
            if pauseOnlineCheckID == displayID {
                pauseOnlineCheckID = nil
                if let waiter = onlineCheckEnteredCont {
                    onlineCheckEnteredCont = nil
                    waiter.resume()
                } else {
                    onlineCheckEntered = true
                }
                if !unblocked, !onlineCheckResumed {
                    await withCheckedContinuation { onlineCheckResumeCont = $0 }
                }
            }
            return onlineDisplays.contains(displayID)
        }
    }

    @Suite("TeardownDeadline Cancellation Race Regression")
    struct TeardownDeadlineTests {
        @Test("Completed tasks never produce false timeouts when the timer task cancels")
        func completedTasksNeverProduceFalseTimeouts() async {
            var falseTimeouts = 0
            for iteration in 0 ..< 3000 {
                let task = Task { iteration }
                let result = await TeardownDeadline.wait(
                    for: task,
                    until: ContinuousClock.now + .seconds(5)
                )
                if result != iteration {
                    falseTimeouts += 1
                }
            }
            #expect(falseTimeouts == 0)
        }

        @Test("Owner release honors a shorter shared deadline passed by caller")
        func ownerReleaseHonorsSharedCallerDeadline() async throws {
            let manager = VetroDisplayManager(
                driver: AlwaysOnlineDriver(),
                serialStore: SingleSerialStore(),
                removalTimeout: .seconds(5),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1440, height: 900),
                aspect: .viewport
            )
            let created = await manager.configure(ownerID: owner, request: request)
            guard case let .virtualDisplay(displayID, _) = created else {
                Issue.record("Expected virtual display, got \(created)")
                return
            }

            let start = ContinuousClock.now
            let receipt = await manager.release(ownerID: owner, deadline: start + .milliseconds(45))
            let elapsed = start.duration(to: .now)
            #expect(receipt == .pendingRemoval([displayID]))
            #expect(elapsed < .seconds(2))

            let defaultTimeoutManager = VetroDisplayManager(
                driver: AlwaysOnlineDriver(),
                serialStore: SingleSerialStore(),
                removalTimeout: .milliseconds(60),
                pollInterval: .milliseconds(10)
            )
            let owner2 = UUID()
            guard case let .virtualDisplay(displayID2, _) = await defaultTimeoutManager.configure(
                ownerID: owner2,
                request: request
            ) else {
                Issue.record("Expected virtual display for default timeout check")
                return
            }
            #expect(await defaultTimeoutManager.release(ownerID: owner2) == .pendingRemoval([displayID2]))
        }

        @Test("releaseAll preserves pending removal IDs inserted while online checks suspend")
        func releaseAllPreservesRemovalIDsAddedDuringOnlineCheck() async throws {
            let driver = ReentrancyRemovalDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: SingleSerialStore(),
                removalTimeout: .seconds(5),
                pollInterval: .milliseconds(10)
            )
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1440, height: 900),
                aspect: .viewport
            )

            let owner1 = UUID()
            guard case let .virtualDisplay(firstID, _) = await manager.configure(ownerID: owner1, request: request)
            else {
                Issue.record("Expected first virtual display")
                return
            }
            let firstReceipt = await manager.release(ownerID: owner1, deadline: ContinuousClock.now + .milliseconds(30))
            #expect(firstReceipt == .pendingRemoval([firstID]))

            let owner2 = UUID()
            await driver.armCreatePause()
            let createTask = Task { await manager.configure(ownerID: owner2, request: request) }
            guard await Self.awaitGate(timeout: .seconds(5), { await driver.waitForCreateEntry() }) else {
                Issue.record("Timed out waiting for paused virtual display creation entry")
                await driver.unblockAll()
                _ = await TeardownDeadline.wait(for: createTask, until: ContinuousClock.now + .seconds(2))
                return
            }

            await driver.armOnlineCheckPause(for: firstID)
            let releaseAllTask = Task {
                await manager.releaseAll(deadline: ContinuousClock.now + .seconds(5))
            }
            guard await Self.awaitGate(timeout: .seconds(5), { await driver.waitForOnlineCheckEntry() }) else {
                Issue.record("Timed out waiting for paused online check entry")
                await driver.unblockAll()
                _ = await TeardownDeadline.wait(for: createTask, until: ContinuousClock.now + .seconds(2))
                _ = await TeardownDeadline.wait(for: releaseAllTask, until: ContinuousClock.now + .seconds(2))
                return
            }

            await driver.resumeCreate()
            let createOutcome = await TeardownDeadline.wait(for: createTask, until: ContinuousClock.now + .seconds(2))
            #expect(createOutcome == .physicalDisplayRequired(.ownerInvalidated))

            let secondID = firstID + 1
            let firstChecksBeforeResume = await driver.onlineCheckCount(for: firstID)
            await driver.setDisplayOffline(firstID)
            await driver.resumeOnlineCheck()

            let secondCheckObserved = await Self.awaitGate(timeout: .seconds(2)) {
                await driver.waitForOnlineCheck(of: secondID)
            }
            if !secondCheckObserved {
                await driver.unblockAll()
            }
            #expect(secondCheckObserved)
            #expect(await driver.onlineCheckCount(for: firstID) == firstChecksBeforeResume)

            await driver.setDisplayOffline(secondID)
            let finalReceipt = await TeardownDeadline.wait(
                for: releaseAllTask,
                until: ContinuousClock.now + .seconds(2)
            )
            #expect(finalReceipt == .removed)
        }

        private static func awaitGate(
            timeout: Duration,
            _ wait: @escaping @Sendable () async -> Void
        ) async -> Bool {
            await TeardownDeadline.wait(
                for: Task {
                    await wait()
                    return true
                },
                until: ContinuousClock.now + timeout
            ) == true
        }
    }
#endif
