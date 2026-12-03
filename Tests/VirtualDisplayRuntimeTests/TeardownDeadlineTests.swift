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
    }
#endif
