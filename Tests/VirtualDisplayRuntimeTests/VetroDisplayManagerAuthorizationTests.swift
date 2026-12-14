#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Dispatch
    import Foundation
    import Synchronization
    import Testing
    @testable import VirtualDisplayRuntime

    private final class EphemeralSerialStore: VirtualDisplaySerialStoring, @unchecked Sendable {
        private let next = Mutex<UInt32>(0)

        func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
            next.withLock { value in
                value &+= 1
                return value
            }
        }
    }

    private final class BoundedSignal: Sendable {
        private struct State {
            var signaled = false
            var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
            var timedOut: Set<UUID> = []
        }

        private let state = Mutex(State())

        func reset() {
            let pending = state.withLock { current -> [CheckedContinuation<Bool, Never>] in
                current.signaled = false
                let list = Array(current.waiters.values)
                current.waiters.removeAll()
                current.timedOut.removeAll()
                return list
            }
            for waiter in pending {
                waiter.resume(returning: false)
            }
        }

        func signal() {
            let pending = state.withLock { current -> [CheckedContinuation<Bool, Never>] in
                current.signaled = true
                let list = Array(current.waiters.values)
                current.waiters.removeAll()
                return list
            }
            for waiter in pending {
                waiter.resume(returning: true)
            }
        }

        func wait(timeout: Duration = .seconds(1)) async -> Bool {
            let waiterID = UUID()
            let timerTask = Task {
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                self.expire(waiterID)
            }
            defer { timerTask.cancel() }
            return await withCheckedContinuation { continuation in
                let immediate: Bool? = state.withLock { current in
                    if current.signaled { return true }
                    if current.timedOut.remove(waiterID) != nil { return false }
                    current.waiters[waiterID] = continuation
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                }
            }
        }

        private func expire(_ waiterID: UUID) {
            let pending = state.withLock { current -> CheckedContinuation<Bool, Never>? in
                if let waiter = current.waiters.removeValue(forKey: waiterID) {
                    return waiter
                }
                if !current.signaled {
                    current.timedOut.insert(waiterID)
                }
                return nil
            }
            pending?.resume(returning: false)
        }
    }

    private actor SlowAuthorizedReleaseDriver: VirtualDisplayDriver {
        private var leases: [UUID: UInt32] = [:]
        private var online: Set<UInt32> = []
        private var nextDisplayID: UInt32 = 950
        private var pauseRelease = false
        private var evaluateAuthOffExecutor = false
        private var onBeforeReleaseAuth: (@Sendable () -> Void)?
        private let releaseEnteredSignal = BoundedSignal()
        private let releaseResumeSignal = BoundedSignal()
        private let releaseCompletedSignal = BoundedSignal()
        private(set) var releaseCompleted = false
        private(set) var releaseCalls = 0

        func setBeforeReleaseAuth(_ hook: (@Sendable () -> Void)?) {
            onBeforeReleaseAuth = hook
        }

        func setEvaluateAuthOffExecutor(_ enabled: Bool) {
            evaluateAuthOffExecutor = enabled
        }

        func armReleasePause() {
            pauseRelease = true
            releaseCompleted = false
            releaseEnteredSignal.reset()
            releaseResumeSignal.reset()
            releaseCompletedSignal.reset()
        }

        func waitForReleaseEntry(timeout: Duration = .seconds(1)) async -> Bool {
            await releaseEnteredSignal.wait(timeout: timeout)
        }

        func resumeRelease() {
            releaseResumeSignal.signal()
        }

        func waitForReleaseCompletion(timeout: Duration = .seconds(1)) async -> Bool {
            await releaseCompletedSignal.wait(timeout: timeout)
        }

        func isAvailable() async -> Bool {
            true
        }

        func createDisplay(
            name _: String,
            mode _: RetinaDisplayMode,
            serial _: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            nextDisplayID += 1
            let leaseID = UUID()
            leases[leaseID] = nextDisplayID
            online.insert(nextDisplayID)
            return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: nextDisplayID)
        }

        func applyMode(leaseID: UUID, mode _: RetinaDisplayMode) async -> Bool {
            leases[leaseID] != nil
        }

        func releaseDisplay(leaseID: UUID) async {
            releaseCalls += 1
            if let displayID = leases.removeValue(forKey: leaseID) {
                online.remove(displayID)
            }
        }

        func releaseDisplay(leaseID: UUID, isAuthorized: @escaping @Sendable () -> Bool) async -> Bool {
            if pauseRelease {
                pauseRelease = false
                releaseEnteredSignal.signal()
                _ = await releaseResumeSignal.wait(timeout: .seconds(2))
            }
            defer {
                releaseCompleted = true
                releaseCompletedSignal.signal()
            }
            if let hook = onBeforeReleaseAuth {
                onBeforeReleaseAuth = nil
                hook()
            }
            let authorized: Bool = if evaluateAuthOffExecutor {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        continuation.resume(returning: isAuthorized())
                    }
                }
            } else {
                isAuthorized()
            }
            guard authorized else {
                return false
            }
            await releaseDisplay(leaseID: leaseID)
            return true
        }

        func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            online.contains(displayID)
        }
    }

    private final class StalledAuthProbe: Sendable {
        struct Snapshot: Sendable {
            var count = 0
            var exited = false
            var timedOutWaiting = false
        }

        private let targetCall: Int
        private let state = Mutex(Snapshot())
        private let entrySignal = BoundedSignal()
        private let exitSignal = BoundedSignal()
        private let gate = DispatchSemaphore(value: 0)

        init(targetCall: Int) {
            self.targetCall = targetCall
        }

        func evaluate() -> Bool {
            let index = state.withLock { current -> Int in
                current.count += 1
                return current.count
            }
            if index == targetCall {
                entrySignal.signal()
                let waitResult = gate.wait(timeout: .now() + .seconds(2))
                state.withLock { current in
                    current.exited = true
                    current.timedOutWaiting = waitResult == .timedOut
                }
                exitSignal.signal()
            }
            return true
        }

        func snapshot() -> Snapshot { state.withLock { $0 } }
        func unblock() { gate.signal() }
        func waitForEntry(timeout: Duration = .seconds(1)) async -> Bool { await entrySignal.wait(timeout: timeout) }
        func waitForExit(timeout: Duration = .seconds(1)) async -> Bool { await exitSignal.wait(timeout: timeout) }
    }

    @Suite("VetroDisplayManager Authorized Release Timeout")
    struct VetroDisplayManagerAuthorizationTests {
        @Test("Release timeout before driver decision keeps lease until confirmed [control:host-live-tcc-vd-timeout]")
        func releaseTimeoutBeforeDriverDecisionDoesNotOrphanVirtualDisplay() async throws {
            let driver = SlowAuthorizedReleaseDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: EphemeralSerialStore(),
                removalTimeout: .milliseconds(35),
                pollInterval: .milliseconds(5)
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            let resolution = await manager.configure(ownerID: owner, request: request, isAuthorized: { true })
            guard case let .virtualDisplay(displayID, _) = resolution else {
                Issue.record("Expected virtual display lease")
                return
            }

            let trusted = Mutex(true)
            await driver.armReleasePause()
            let releaseCall = Task {
                await manager.releaseIfAuthorized(ownerID: owner, isAuthorized: { trusted.withLock { $0 } })
            }
            let enteredRelease = await driver.waitForReleaseEntry(timeout: .seconds(1))
            #expect(enteredRelease)
            let result = await releaseCall.value
            #expect(result == .timedOutUnstarted)
            #expect(await manager.hasActiveLease)
            #expect(await driver.isDisplayOnline(displayID))

            await driver.resumeRelease()
            let completedRelease = await driver.waitForReleaseCompletion(timeout: .seconds(1))
            #expect(completedRelease)

            let releaseCallsAfterTimeout = await driver.releaseCalls
            let stillOnline = await driver.isDisplayOnline(displayID)
            let stillLeased = await manager.hasActiveLease
            #expect(releaseCallsAfterTimeout == 0 && stillOnline && stillLeased)

            let teardownReceipt = await manager.releaseAll()
            let releaseCallsAfterTeardown = await driver.releaseCalls
            let onlineAfterTeardown = await driver.isDisplayOnline(displayID)
            let leasedAfterTeardown = await manager.hasActiveLease
            #expect(teardownReceipt == .removed)
            #expect(releaseCallsAfterTeardown == 1 && !onlineAfterTeardown && !leasedAfterTeardown)
            assertAuthorizedReleaseGateBoundaries()
        }

        private func assertAuthorizedReleaseGateBoundaries() {
            let deadline = ContinuousClock.now + .milliseconds(10)
            let atDeadlineGate = AuthorizedReleaseGate(deadline: deadline, now: { deadline })
            #expect(atDeadlineGate.evaluate(isAuthorized: { true }) == false)
            #expect(atDeadlineGate.expireIfUnauthorized() == false)

            let clockBox = Mutex(deadline - .milliseconds(2))
            let crossingGate = AuthorizedReleaseGate(deadline: deadline, now: { clockBox.withLock { $0 } })
            let approvedAcrossDeadline = crossingGate.evaluate {
                clockBox.withLock { $0 = deadline }
                return true
            }
            #expect(approvedAcrossDeadline == false)
            #expect(crossingGate.wasRejectedByDeadline == true)
            #expect(crossingGate.expireIfUnauthorized() == false)

            let falseCrossingClock = Mutex(deadline - .milliseconds(2))
            let falseCrossingGate = AuthorizedReleaseGate(
                deadline: deadline,
                now: { falseCrossingClock.withLock { $0 } }
            )
            let deniedAcrossDeadline = falseCrossingGate.evaluate {
                falseCrossingClock.withLock { $0 = deadline }
                return false
            }
            #expect(deniedAcrossDeadline == false)
            #expect(falseCrossingGate.wasRejectedByDeadline == true)
            #expect(falseCrossingGate.expireIfUnauthorized() == false)

            let beforeDeadlineGate = AuthorizedReleaseGate(deadline: deadline, now: { deadline - .milliseconds(1) })
            #expect(beforeDeadlineGate.evaluate(isAuthorized: { true }) == true)
        }

        @Test("Driver deadline rejection returns timedOutUnstarted [control:host-live-tcc-vd-driver-first]")
        func driverDeadlineRejectionBeforeTimerReturnsTimedOutUnstarted() async throws {
            let clockBox = Mutex(ContinuousClock.now)
            let driver = SlowAuthorizedReleaseDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: EphemeralSerialStore(),
                removalTimeout: .seconds(5),
                pollInterval: .milliseconds(5),
                now: { clockBox.withLock { $0 } }
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            let resolution = await manager.configure(ownerID: owner, request: request, isAuthorized: { true })
            guard case let .virtualDisplay(displayID, _) = resolution else {
                Issue.record("Expected virtual display lease")
                return
            }

            await driver.setBeforeReleaseAuth {
                clockBox.withLock { $0 += .seconds(5) }
            }
            let startedAt = ContinuousClock.now
            let result = await manager.releaseIfAuthorized(ownerID: owner, isAuthorized: { true })
            let elapsed = ContinuousClock.now - startedAt
            let driverReturnedBeforeTimer = await driver.releaseCompleted
            let releaseCalls = await driver.releaseCalls
            let online = await driver.isDisplayOnline(displayID)
            let leased = await manager.hasActiveLease
            #expect(result == .timedOutUnstarted)
            #expect(driverReturnedBeforeTimer && elapsed < .seconds(1))
            #expect(releaseCalls == 0 && online && leased)

            let falseAfterDeadlineResult = await manager.releaseIfAuthorized(ownerID: owner) {
                clockBox.withLock { $0 += .seconds(5) }
                return false
            }
            let driverFalseCalls = Mutex(0)
            let driverFalseAfterDeadlineResult = await manager.releaseIfAuthorized(ownerID: owner) {
                let count = driverFalseCalls.withLock { current -> Int in
                    current += 1
                    return current
                }
                if count == 2 {
                    clockBox.withLock { $0 += .seconds(5) }
                    return false
                }
                return true
            }
            let releaseCallsAfterFalse = await driver.releaseCalls
            let onlineAfterFalse = await driver.isDisplayOnline(displayID)
            let leasedAfterFalse = await manager.hasActiveLease
            #expect(falseAfterDeadlineResult == .timedOutUnstarted)
            #expect(driverFalseCalls.withLock { $0 } == 2 && driverFalseAfterDeadlineResult == .timedOutUnstarted)
            #expect(releaseCallsAfterFalse == 0 && onlineAfterFalse && leasedAfterFalse)
        }

        @Test("Stalled trust check across deadline bounds releaseIfAuthorized [control:host-live-tcc-vd-stalled-auth]")
        func stalledTrustCheckAcrossDeadlineDoesNotBlockTimeoutOrApproveRelease() async throws {
            let driver = SlowAuthorizedReleaseDriver()
            await driver.setEvaluateAuthOffExecutor(true)
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: EphemeralSerialStore(),
                removalTimeout: .milliseconds(120),
                pollInterval: .milliseconds(5)
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            let resolution = await manager.configure(ownerID: owner, request: request, isAuthorized: { true })
            guard case let .virtualDisplay(displayID, _) = resolution else {
                Issue.record("Expected virtual display lease")
                return
            }

            let probe = StalledAuthProbe(targetCall: 2)
            defer { probe.unblock() }
            let startedAt = ContinuousClock.now
            let result = await manager.releaseIfAuthorized(ownerID: owner, isAuthorized: { probe.evaluate() })
            let elapsed = ContinuousClock.now - startedAt
            let duringTimeout = probe.snapshot()
            #expect(result == .timedOutUnstarted)
            #expect(duringTimeout.count == 2 && !duringTimeout.exited && elapsed < .seconds(1))

            probe.unblock()
            let completedRelease = await driver.waitForReleaseCompletion(timeout: .seconds(1))
            #expect(completedRelease)

            let afterUnblock = probe.snapshot()
            let releaseCalls = await driver.releaseCalls
            let online = await driver.isDisplayOnline(displayID)
            let leased = await manager.hasActiveLease
            #expect(!afterUnblock.timedOutWaiting && releaseCalls == 0 && online && leased)
        }

        @Test(
            "Stalled first trust check stays bounded and unblocks actor [control:host-live-tcc-vd-stalled-first-auth]"
        )
        func stalledFirstTrustCheckDoesNotBlockActorOrExceedDeadline() async throws {
            let driver = SlowAuthorizedReleaseDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: EphemeralSerialStore(),
                removalTimeout: .milliseconds(120),
                pollInterval: .milliseconds(5)
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            let resolution = await manager.configure(ownerID: owner, request: request, isAuthorized: { true })
            guard case let .virtualDisplay(displayID, _) = resolution else {
                Issue.record("Expected virtual display lease")
                return
            }

            let probe = StalledAuthProbe(targetCall: 1)
            defer { probe.unblock() }
            let startedAt = ContinuousClock.now
            let releaseCall = Task {
                await manager.releaseIfAuthorized(ownerID: owner, isAuthorized: { probe.evaluate() })
            }
            let entered = await probe.waitForEntry(timeout: .seconds(1))
            #expect(entered)

            let actorCheckStarted = ContinuousClock.now
            let leasedWhileStalled = await manager.hasActiveLease
            let actorCheckElapsed = ContinuousClock.now - actorCheckStarted

            let result = await releaseCall.value
            let elapsed = ContinuousClock.now - startedAt
            let duringTimeout = probe.snapshot()
            #expect(leasedWhileStalled && actorCheckElapsed < .milliseconds(500))
            #expect(result == .timedOutUnstarted)
            #expect(duringTimeout.count == 1 && !duringTimeout.exited && elapsed < .seconds(1))

            probe.unblock()
            let exited = await probe.waitForExit(timeout: .seconds(1))
            #expect(exited)
            let afterUnblock = probe.snapshot()
            let releaseCalls = await driver.releaseCalls
            let online = await driver.isDisplayOnline(displayID)
            let leased = await manager.hasActiveLease
            #expect(!afterUnblock.timedOutWaiting && releaseCalls == 0 && online && leased)
        }
    }
#endif
