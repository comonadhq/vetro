#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("Only This Display: The Layout Returns Before the Display Goes Away", .timeLimit(.minutes(1)))
    struct OnlyThisDisplayDriverTests {
        enum End: CaseIterable, Sendable {
            case endOfTheSession
            case endOfTheSharing
            case lostPermission
        }

        @Test("Each end of the display returns the layout first [control:only-display-order]", arguments: End.allCases)
        func layoutReturnsFirst(end: End) async throws {
            let rig = Rig()
            let displayID = try await rig.showDisplay()
            let (ends, continuation) = AsyncStream<Void>.makeStream()
            #expect(await rig.driver.turnOn(displayID: displayID) { continuation.yield() })

            switch end {
            case .endOfTheSession: _ = await rig.manager.release(ownerID: rig.ownerID)
            case .endOfTheSharing: _ = await rig.manager.releaseAll()
            case .lostPermission: _ = await rig.manager.releaseIfAuthorized(ownerID: rig.ownerID) { true }
            }

            #expect(rig.log.entries == ["create 901", "hold 901", "let go 901", "release 901"])
            #expect(await !rig.driver.isOn)
            _ = await ends.first { _ in true }
        }

        @Test("A release during a return waits for it [control:only-display-release-waits]")
        func releaseWaitsForTheReturn() async throws {
            let rig = Rig()
            let displayID = try await rig.showDisplay()
            #expect(await rig.driver.turnOn(displayID: displayID) {})
            await rig.screens.holdNextReturn()
            let off = Task { await rig.driver.turnOff() }
            await rig.screens.waitUntilReturning()
            let release = Task { await rig.manager.release(ownerID: rig.ownerID) }
            try await Task.sleep(for: .milliseconds(30))
            let duringTheReturn = rig.log.entries
            await rig.screens.finishHeldReturn()
            await off.value
            _ = await release.value

            #expect(duringTheReturn == ["create 901", "hold 901", "let go 901"])
            #expect(rig.log.entries == duringTheReturn + ["release 901"])
        }

        @Test("With the function off, the driver gets the same calls as before [control:only-display-off]")
        func functionOffChangesNothing() async throws {
            let rig = Rig()
            _ = try await rig.showDisplay()
            _ = await rig.manager.release(ownerID: rig.ownerID)

            #expect(rig.log.entries == ["create 901", "release 901"])
        }

        @Test("Only a live display can hold the screens [control:only-display-live]")
        func deadDisplayHoldsNothing() async throws {
            let rig = Rig()
            #expect(await !rig.driver.turnOn(displayID: 901) {})
            let displayID = try await rig.showDisplay()
            _ = await rig.manager.release(ownerID: rig.ownerID)
            #expect(await !rig.driver.turnOn(displayID: displayID) {})

            #expect(rig.log.entries == ["create 901", "release 901"])
        }

        @Test("An end during the start wins, and a new start works after it [control:only-display-race]")
        func endDuringTheStartWins() async throws {
            let rig = Rig()
            let displayID = try await rig.showDisplay()
            await rig.screens.holdNextStart()
            let first = Task { await rig.driver.turnOn(displayID: displayID) {} }
            await rig.screens.waitUntilStarting()
            await rig.driver.turnOff()
            let second = Task { await rig.driver.turnOn(displayID: displayID) {} }
            let isSecondOn = await second.value
            await rig.screens.finishHeldStart(isHeld: false)

            #expect(await !first.value)
            #expect(isSecondOn)
            #expect(await rig.driver.isOn)
        }

        @Test("A hold that ends by itself turns the function off one time [control:only-display-hold-end]")
        func holdThatEndsTurnsOff() async throws {
            let rig = Rig()
            let displayID = try await rig.showDisplay()
            let ends = Mutex(0)
            #expect(await rig.driver.turnOn(displayID: displayID) { ends.withLock { $0 += 1 } })

            await rig.screens.endByItself()
            await rig.screens.endByItself()
            #expect(await !rig.driver.isOn)
            _ = await rig.manager.release(ownerID: rig.ownerID)
            try await Task.sleep(for: .milliseconds(20))

            #expect(ends.withLock { $0 } == 1)
            #expect(rig.log.entries == ["create 901", "hold 901", "release 901"])
        }
    }

    private struct Rig {
        let log = CallLog()
        let screens: FakeScreensHold
        let driver: OnlyThisDisplayDriver
        let manager: VetroDisplayManager
        let ownerID = UUID()

        init() {
            screens = FakeScreensHold(log: log)
            driver = OnlyThisDisplayDriver(base: LoggingDisplayDriver(log: log), screens: screens)
            manager = VetroDisplayManager(driver: driver, serialStore: CountingSerialStore())
        }

        func showDisplay() async throws -> UInt32 {
            let request = try VirtualDisplayRequest(
                viewport: ViewportPixels(width: 1200, height: 2600),
                aspect: .viewport
            )
            _ = await manager.configure(ownerID: ownerID, request: request)
            return try #require(await manager.activeVirtualDisplayID(for: ownerID))
        }
    }

    private final class CallLog: Sendable {
        private let calls = Mutex<[String]>([])

        var entries: [String] {
            calls.withLock(\.self)
        }

        func add(_ entry: String) {
            calls.withLock { $0.append(entry) }
        }
    }

    private struct CountingSerialStore: VirtualDisplaySerialStoring {
        func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
            1
        }
    }

    private actor LoggingDisplayDriver: VirtualDisplayDriver {
        private let log: CallLog
        private var displayIDs: [UUID: UInt32] = [:]

        init(log: CallLog) {
            self.log = log
        }

        func isAvailable() async -> Bool { true }

        func createDisplay(name _: String, mode _: RetinaDisplayMode, serial _: UInt32) async
            -> VirtualDisplayHandleInfo? {
            let info = VirtualDisplayHandleInfo(leaseID: UUID(), displayID: 901)
            displayIDs[info.leaseID] = info.displayID
            log.add("create \(info.displayID)")
            return info
        }

        func applyMode(leaseID: UUID, mode _: RetinaDisplayMode) async -> Bool {
            displayIDs[leaseID] != nil
        }

        func releaseDisplay(leaseID: UUID) async {
            if let displayID = displayIDs.removeValue(forKey: leaseID) {
                log.add("release \(displayID)")
            }
        }

        func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            displayIDs.values.contains(displayID)
        }
    }

    private actor FakeScreensHold: MacScreensHolding {
        private let log: CallLog
        private var onEnd: (@Sendable () async -> Void)?
        private var holdsNextStart = false
        private var starting: CheckedContinuation<Void, Never>?
        private var heldStart: CheckedContinuation<Bool, Never>?
        private var holdsNextReturn = false
        private var returning: CheckedContinuation<Void, Never>?
        private var heldReturn: CheckedContinuation<Void, Never>?

        init(log: CallLog) {
            self.log = log
        }

        func holdNextStart() { holdsNextStart = true }

        func waitUntilStarting() async {
            if heldStart == nil {
                await withCheckedContinuation { starting = $0 }
            }
        }

        func finishHeldStart(isHeld: Bool) {
            heldStart?.resume(returning: isHeld)
            heldStart = nil
        }

        func endByItself() async {
            await onEnd?()
        }

        func hold(on displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool {
            log.add("hold \(displayID)")
            self.onEnd = onEnd
            guard holdsNextStart else {
                return true
            }
            holdsNextStart = false
            return await withCheckedContinuation { continuation in
                heldStart = continuation
                starting?.resume()
                starting = nil
            }
        }

        func holdNextReturn() { holdsNextReturn = true }

        func waitUntilReturning() async {
            if heldReturn == nil {
                await withCheckedContinuation { returning = $0 }
            }
        }

        func finishHeldReturn() {
            heldReturn?.resume()
            heldReturn = nil
        }

        func letGo(of displayID: UInt32) async {
            log.add("let go \(displayID)")
            guard holdsNextReturn else {
                return
            }
            holdsNextReturn = false
            await withCheckedContinuation { continuation in
                heldReturn = continuation
                returning?.resume()
                returning = nil
            }
        }
    }
#endif
