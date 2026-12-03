#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import VirtualDisplayRuntime

    private final class StubSerialStore: VirtualDisplaySerialStoring, @unchecked Sendable {
        private let lock = NSLock()
        private var current: UInt32
        var failNextWrite = false
        private(set) var reservedSerials: [UInt32] = []

        init(startingAt: UInt32 = 0) {
            current = startingAt
        }

        func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
            lock.lock()
            defer { lock.unlock() }
            if failNextWrite {
                failNextWrite = false
                throw .persistenceFailed("disk full")
            }
            guard current < UInt32.max else {
                throw .serialExhausted
            }
            current += 1
            reservedSerials.append(current)
            return current
        }
    }

    private actor FakeVirtualDisplayDriver: VirtualDisplayDriver {
        var available = true
        var failNextCreate = false
        var failNextApply = false
        var stayOnlineAfterRelease = false
        private var nextDisplayID: UInt32 = 900
        private(set) var createCalls: [(serial: UInt32, mode: RetinaDisplayMode)] = []
        private(set) var applyCalls: [(leaseID: UUID, mode: RetinaDisplayMode)] = []
        private(set) var releasedLeases: [UUID] = []
        private var onlineDisplays: Set<UInt32> = []
        private var leaseDisplayIDs: [UUID: UInt32] = [:]
        private var pauseNextCreate = false
        private var createEntered = false
        private var createEnteredContinuation: CheckedContinuation<Void, Never>?
        private var createResumeContinuation: CheckedContinuation<Void, Never>?

        func setAvailable(_ value: Bool) {
            available = value
        }

        func setFailNextCreate(_ value: Bool) {
            failNextCreate = value
        }

        func setFailNextApply(_ value: Bool) {
            failNextApply = value
        }

        func setStayOnlineAfterRelease(_ value: Bool) {
            stayOnlineAfterRelease = value
        }

        func armCreatePause() {
            pauseNextCreate = true
            createEntered = false
        }

        func waitForCreateEntry() async {
            if createEntered {
                createEntered = false
                return
            }
            await withCheckedContinuation { continuation in
                createEnteredContinuation = continuation
            }
        }

        func resumePausedCreate() {
            createResumeContinuation?.resume()
            createResumeContinuation = nil
        }

        func isAvailable() async -> Bool {
            available
        }

        func createDisplay(
            name _: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            createCalls.append((serial, mode))
            if pauseNextCreate {
                pauseNextCreate = false
                if let waiter = createEnteredContinuation {
                    createEnteredContinuation = nil
                    waiter.resume()
                } else {
                    createEntered = true
                }
                await withCheckedContinuation { continuation in
                    createResumeContinuation = continuation
                }
            }
            if failNextCreate {
                failNextCreate = false
                return nil
            }
            nextDisplayID += 1
            let leaseID = UUID()
            let displayID = nextDisplayID
            leaseDisplayIDs[leaseID] = displayID
            onlineDisplays.insert(displayID)
            return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: displayID)
        }

        func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool {
            applyCalls.append((leaseID, mode))
            if failNextApply {
                failNextApply = false
                return false
            }
            return leaseDisplayIDs[leaseID] != nil
        }

        func releaseDisplay(leaseID: UUID) async {
            releasedLeases.append(leaseID)
            if let displayID = leaseDisplayIDs.removeValue(forKey: leaseID), !stayOnlineAfterRelease {
                onlineDisplays.remove(displayID)
            }
        }

        func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            onlineDisplays.contains(displayID)
        }
    }

    @Suite("VetroDisplayManager Lifecycle, Serial Durability, and Bounded Teardown")
    struct VetroDisplayManagerTests {
        @Test("Durable serial reservation precedes SPI creation [control:vd-serial-monotonic]")
        func durableSerialReservationAndNoReuseAfterFailure() async throws {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("vetro-serial-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let fileURL = tempDir.appendingPathComponent("serial.dat")

            let fileStore1 = FileVirtualDisplaySerialStore(fileURL: fileURL)
            #expect(try fileStore1.reserveNextSerial() == 1)
            let fileStore2 = FileVirtualDisplaySerialStore(fileURL: fileURL)
            #expect(try fileStore2.reserveNextSerial() == 2)

            let stubStore = StubSerialStore()
            let driver = FakeVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: stubStore,
                removalTimeout: .milliseconds(80),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1179, height: 2556),
                aspect: .viewport
            )

            stubStore.failNextWrite = true
            let failedWrite = await manager.configure(ownerID: owner, request: request)
            #expect(failedWrite == .physicalDisplayRequired(.serialUnavailable))
            #expect(await driver.createCalls.isEmpty)

            await driver.setFailNextCreate(true)
            let failedCreate = await manager.configure(ownerID: owner, request: request)
            #expect(failedCreate == .physicalDisplayRequired(.creationFailed))
            #expect(stubStore.reservedSerials == [1])

            let succeeded = await manager.configure(ownerID: owner, request: request)
            guard case .virtualDisplay = succeeded else {
                Issue.record("Expected virtual display on retry, got \(succeeded)")
                return
            }
            #expect(stubStore.reservedSerials == [1, 2])
            #expect(await driver.createCalls.map(\.serial) == [1, 2])
        }

        @Test("Live mode apply keeps displayID and rejection preserves prior mode [control:vd-virtual-lifecycle]")
        func liveModeApplyAndRejectionRollback() async throws {
            let driver = FakeVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: StubSerialStore(),
                removalTimeout: .milliseconds(80),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let initialRequest = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            let first = await manager.configure(ownerID: owner, request: initialRequest)
            guard case let .virtualDisplay(firstID, firstMode) = first else {
                Issue.record("Expected virtualDisplay, got \(first)")
                return
            }

            let overrideRequest = VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
            let second = await manager.configure(ownerID: owner, request: overrideRequest)
            guard case let .virtualDisplay(secondID, secondMode) = second else {
                Issue.record("Expected live mode apply, got \(second)")
                return
            }
            #expect(secondID == firstID)
            #expect(secondMode.pointWidth == 1920)
            #expect(secondMode.pointHeight == 1200)
            #expect(await driver.createCalls.count == 1)

            await driver.setFailNextApply(true)
            let rejected = await manager.configure(ownerID: owner, request: initialRequest)
            #expect(rejected == .unchanged(id: firstID, mode: secondMode, rejection: .applyRejected))
            #expect(await driver.createCalls.count == 1)
            #expect(firstMode != secondMode)
        }

        @Test("Missing SPI falls back cleanly without consuming serials [control:vd-spi-fallback]")
        func missingSPIFallsBackWithoutConsumingSerial() async throws {
            let store = StubSerialStore()
            let driver = FakeVirtualDisplayDriver()
            await driver.setAvailable(false)
            let manager = VetroDisplayManager(driver: driver, serialStore: store)
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1200, height: 800),
                aspect: .viewport
            )

            let result = await manager.configure(ownerID: UUID(), request: request)
            #expect(result == .physicalDisplayRequired(.unavailable))
            #expect(store.reservedSerials.isEmpty)

            let physicalOnly = PhysicalDisplayOnly()
            let excluded = await physicalOnly.configure(ownerID: UUID(), request: request)
            #expect(excluded == .physicalDisplayRequired(.buildExcluded))
        }

        @Test("Mid-flight invalidation and bounded teardown report pendingRemoval [control:vd-bounded-teardown]")
        func midFlightInvalidationAndBoundedRemovalWait() async throws {
            let driver = FakeVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: StubSerialStore(),
                removalTimeout: .milliseconds(60),
                pollInterval: .milliseconds(10)
            )
            let ownerA = UUID()
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1200, height: 800),
                aspect: .viewport
            )

            await driver.armCreatePause()
            let createTask = Task { await manager.configure(ownerID: ownerA, request: request) }
            await driver.waitForCreateEntry()

            await manager.invalidateOwner(ownerA)
            await driver.resumePausedCreate()
            let outcome = await createTask.value
            #expect(outcome == .physicalDisplayRequired(.ownerInvalidated))
            #expect(await manager.hasActiveLease == false)
            #expect(await driver.releasedLeases.count == 1)

            await driver.setStayOnlineAfterRelease(true)
            let ownerB = UUID()
            let createdB = await manager.configure(ownerID: ownerB, request: request)
            guard case let .virtualDisplay(displayIDB, _) = createdB else {
                Issue.record("Expected ownerB virtual display, got \(createdB)")
                return
            }
            let wrongOwnerRelease = await manager.release(ownerID: ownerA)
            #expect(wrongOwnerRelease == .removed)
            #expect(await manager.activeVirtualDisplayID(for: ownerB) == displayIDB)

            let receipt = await manager.release(ownerID: ownerB)
            #expect(receipt == .pendingRemoval([displayIDB]))
            #expect(await manager.hasActiveLease == false)
        }

        @Test("Lease release allows same-session re-enable until invalidated")
        func releaseAllowsSameOwnerReenableUntilInvalidated() async throws {
            let driver = FakeVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: StubSerialStore(),
                removalTimeout: .milliseconds(60),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1440, height: 900),
                aspect: .viewport
            )

            let first = await manager.configure(ownerID: owner, request: request)
            guard case let .virtualDisplay(firstID, _) = first else {
                Issue.record("Expected initial virtual display, got \(first)")
                return
            }
            #expect(await manager.release(ownerID: owner) == .removed)
            #expect(await manager.hasActiveLease == false)

            let reenabled = await manager.configure(ownerID: owner, request: request)
            guard case let .virtualDisplay(secondID, _) = reenabled else {
                Issue.record("Expected same owner to re-enable virtual display, got \(reenabled)")
                return
            }
            #expect(secondID != firstID)
            #expect(await manager.activeVirtualDisplayID(for: owner) == secondID)

            await manager.invalidateOwner(owner)
            #expect(await manager.release(ownerID: owner) == .removed)
            let afterTeardown = await manager.configure(ownerID: owner, request: request)
            #expect(afterTeardown == .physicalDisplayRequired(.ownerInvalidated))
        }

        @Test("releaseAll waits on in-flight creation and reports pendingRemoval past deadline")
        func releaseAllAccountsForInFlightCreationUnderSingleDeadline() async throws {
            let driver = FakeVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: StubSerialStore(),
                removalTimeout: .milliseconds(60),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1200, height: 800),
                aspect: .viewport
            )

            await driver.armCreatePause()
            let stuckCreate = Task { await manager.configure(ownerID: owner, request: request) }
            await driver.waitForCreateEntry()

            let stuckReceipt = await manager.releaseAll(deadline: ContinuousClock.now + .milliseconds(30))
            #expect(stuckReceipt == .pendingRemoval([]))
            await driver.resumePausedCreate()
            #expect(await stuckCreate.value == .physicalDisplayRequired(.ownerInvalidated))
            #expect(await manager.hasActiveLease == false)
            #expect(await driver.releasedLeases.count == 1)

            let owner2 = UUID()
            await driver.armCreatePause()
            let quickCreate = Task { await manager.configure(ownerID: owner2, request: request) }
            await driver.waitForCreateEntry()
            let releaseTask = Task { await manager.releaseAll() }
            try await Task.sleep(for: .milliseconds(15))
            await driver.resumePausedCreate()
            #expect(await releaseTask.value == .removed)
            #expect(await quickCreate.value == .physicalDisplayRequired(.ownerInvalidated))
            #expect(await driver.releasedLeases.count == 2)
        }

        @Test("releaseAll stays bounded when driver is busy in live applyMode")
        func releaseAllStaysBoundedWhenDriverBusyInLiveApplyMode() async throws {
            let driver = BlockingApplyVirtualDisplayDriver()
            let manager = VetroDisplayManager(
                driver: driver,
                serialStore: StubSerialStore(),
                removalTimeout: .milliseconds(60),
                pollInterval: .milliseconds(10)
            )
            let owner = UUID()
            let viewport = try ViewportPixels(width: 2360, height: 1640)
            let created = await manager.configure(
                ownerID: owner,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            )
            guard case let .virtualDisplay(displayID, _) = created else {
                Issue.record("Expected virtual display, got \(created)")
                return
            }

            let applyTask = Task {
                await manager.configure(
                    ownerID: owner,
                    request: VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
                )
            }
            await driver.waitForApplyEntry()

            let receiptBox = Mutex<DisplayReleaseReceipt?>(nil)
            let releaseTask = Task {
                let receipt = await manager.releaseAll(deadline: ContinuousClock.now + .milliseconds(60))
                receiptBox.withLock { $0 = receipt }
            }
            try await Task.sleep(for: .milliseconds(200))
            let receiptBeforeApplyResumed = receiptBox.withLock { $0 }
            await driver.resumeApply()
            _ = await applyTask.value
            await releaseTask.value
            try await Task.sleep(for: .milliseconds(30))

            #expect(receiptBeforeApplyResumed == .pendingRemoval([displayID]))
            #expect(await manager.hasActiveLease == false)
            #expect(await driver.releasedCount() == 1)
        }
    }

    private actor BlockingApplyVirtualDisplayDriver: VirtualDisplayDriver {
        private var leaseID: UUID?
        private var online = false
        private var applyInFlight = false
        private var applyEntered = false
        private var applyEnteredContinuation: CheckedContinuation<Void, Never>?
        private var applyWaiters: [CheckedContinuation<Void, Never>] = []
        private var releasedLeases: [UUID] = []

        func isAvailable() async -> Bool {
            true
        }

        func createDisplay(
            name _: String,
            mode _: RetinaDisplayMode,
            serial _: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            let id = UUID()
            leaseID = id
            online = true
            return VirtualDisplayHandleInfo(leaseID: id, displayID: 951)
        }

        func applyMode(leaseID _: UUID, mode _: RetinaDisplayMode) async -> Bool {
            applyInFlight = true
            if let waiter = applyEnteredContinuation {
                applyEnteredContinuation = nil
                waiter.resume()
            } else {
                applyEntered = true
            }
            await withCheckedContinuation { continuation in
                applyWaiters.append(continuation)
            }
            applyInFlight = false
            return true
        }

        func releaseDisplay(leaseID: UUID) async {
            if applyInFlight {
                await withCheckedContinuation { continuation in
                    applyWaiters.append(continuation)
                }
            }
            releasedLeases.append(leaseID)
            online = false
        }

        func isDisplayOnline(_: UInt32) async -> Bool {
            if applyInFlight {
                await withCheckedContinuation { continuation in
                    applyWaiters.append(continuation)
                }
            }
            return online
        }

        func waitForApplyEntry() async {
            if applyEntered {
                applyEntered = false
                return
            }
            await withCheckedContinuation { continuation in
                applyEnteredContinuation = continuation
            }
        }

        func resumeApply() {
            let waiters = applyWaiters
            applyWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
        }

        func releasedCount() -> Int {
            releasedLeases.count
        }
    }
#endif
