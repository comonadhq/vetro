import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Host Menu Commands", .timeLimit(.minutes(1)))
@MainActor
struct HostMenuCommandTests {
    @Test("The phone finds a command of the front app and runs it one time [control:host-menu-run]")
    func phoneFindsAndRunsACommand() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }

        let answer = try await mac.search("save")
        let row = try MenuCommandMatch(command: mac.command("Save"), isAvailable: true, shortcut: nil)
        #expect(try answer == .found(MenuMatches(app: MenuMac.app(), rows: [row], hasMore: false)))

        #expect(try await mac.run("Save") == .pressed)
        #expect(mac.menus.pressed == ["Save"])
    }

    @Test("Each blocked state names its reason, sends no names and runs nothing [control:host-menu-blocked]")
    func blockedMacNamesItsReason() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }

        mac.harness.powerPort.setScreenLocked(true)
        #expect(try await mac.search("save") == .inputBlocked(.screenLocked))
        #expect(try await mac.run("Save") == .inputBlocked(.screenLocked))
        mac.harness.powerPort.setScreenLocked(false)

        mac.harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.search("save") == .inputBlocked(.passwordField))
        #expect(try await mac.run("Save") == .inputBlocked(.passwordField))
        mac.harness.powerPort.setSecureEventInputEnabled(false)

        await mac.harness.controller.setViewOnly(true)
        #expect(try await mac.search("save") == .inputBlocked(.viewOnly))
        #expect(try await mac.run("Save") == .inputBlocked(.viewOnly))
        #expect(mac.menus.pressed.isEmpty)
    }

    @Test("A Mac that locks during a search sends the reason and no names")
    func lockDuringASearch() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        let power = mac.harness.powerPort
        mac.menus.state.withLock { $0.onRead = { power.setScreenLocked(true) } }

        #expect(try await mac.search("save") == .inputBlocked(.screenLocked))
    }

    @Test("An answer that waits loses its names when the Mac is blocked [control:host-menu-send]")
    func waitingAnswerLosesItsNames() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        let permit = mac.harness.controller.makeLiveMenuSendAuthorization()
        #expect(sendsNames(permit))

        mac.harness.powerPort.setSecureEventInputEnabled(true)
        #expect(!sendsNames(permit))
        mac.harness.powerPort.setSecureEventInputEnabled(false)
        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
        #expect(!sendsNames(permit))
        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = false
        await mac.harness.controller.setViewOnly(true)
        #expect(!sendsNames(permit))
        await mac.harness.controller.setViewOnly(false)
        #expect(sendsNames(permit))
        mac.harness.powerPort.setScreenLocked(true)
        #expect(!sendsNames(permit))
    }

    private func sendsNames(_ permit: ControlSendAuthorization) -> Bool {
        let choice = Mutex(false)
        permit.performSelectedSubmit { isPrimary in choice.withLock { $0 = isPrimary } }
        return choice.withLock { $0 } && permit.isAuthorized()
    }

    @Test("A Mac where a person stopped sharing sends no names")
    func stoppedSharingSendsNoNames() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.harness.controller.surfaceState.isCaptureSuppressedByUserStop = true

        #expect(try await mac.search("save") == .inputBlocked(.sharingStopped))
        #expect(try await mac.run("Save") == .inputBlocked(.sharingStopped))
    }

    @Test("A closed password field opens the search again [control:host-menu-password]")
    func closedPasswordFieldOpensTheSearch() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.run("Save") == .inputBlocked(.passwordField))
        #expect(mac.harness.controller.surfaceState.lastSentInputBlock == .passwordField)

        mac.harness.powerPort.setSecureEventInputEnabled(false)
        _ = try await mac.search("save")
        #expect(mac.harness.controller.surfaceState.lastSentInputBlock == nil)
    }

    @Test("A run for an earlier picture or another app does nothing [control:host-menu-stale]")
    func staleRunDoesNothing() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }

        #expect(try await mac.run("Save", revision: mac.revision + 1) == .notReady)
        mac.observer.front = nil
        #expect(try await mac.run("Save") == .appNotInFront)
        #expect(try await mac.search("save") == .noMenus)
        #expect(mac.menus.pressed.isEmpty)
    }

    @Test("A command that lifts a held key tells the phone one time [control:host-menu-lifts]")
    func commandTellsThePhoneOfItsLift() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        let shift = InputEvent.key(scancode: 0x38, isDown: true, modifiers: [.shift])
        let input = try SurfaceInput(surfaceRevision: mac.revision, event: shift)
        try await mac.harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))

        #expect(try await mac.run("Save") == .pressed)
        if mac.messagesOfALift() == 0 {
            _ = try await mac.harness.awaitMessage { $0 == .device(.letGo) ? true : nil }
        }
        #expect(try await mac.run("Save") == .pressed)
        try await mac.send(.ping(timestampMs: 5))
        try await mac.harness.awaitPong(timestampMs: 5)
        #expect(mac.messagesOfALift() == 1)
        #expect(await !mac.harness.controller.inputEngine.hasHeldInputs)
    }

    @Test("During a slow search, input continues, and only the newest search gets an answer [control:host-menu-newest]")
    func slowSearchBlocksNothing() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        let slowApp = DispatchSemaphore(value: 0)
        let isReading = Mutex(false)
        mac.menus.state.withLock {
            $0.onRead = {
                if isReading.withLock({ let isFirst = !$0
                    $0 = true
                    return isFirst }) {
                    slowApp.wait()
                }
            }
        }
        let first = UUID()
        let second = UUID()

        try await mac.send(.searchMenuCommands(requestID: first, text: MenuSearchText("sa")))
        while !isReading.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await mac.send(.searchMenuCommands(requestID: second, text: MenuSearchText("save")))
        try await mac.send(.ping(timestampMs: 9))
        try await mac.harness.awaitPong(timestampMs: 9)
        slowApp.signal()
        _ = try await mac.answer(to: second)

        #expect(mac.answeredSearches() == [second])
    }

    @Test("On a full connection, only the newest search waits for its answer [control:host-menu-one-waits]")
    func fullConnectionKeepsOneSearch() async throws {
        let mac = try await MenuMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let fullConnection = HostBoundedPauseGate()
        try await #require(controller.sessionArbiter)
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                await fullConnection.pauseOnce()
                try await proceed()
            }
        let searches = (0 ..< 20).map { _ in UUID() }

        try await fullConnection.releasingOnExit {
            for id in searches {
                try await mac.send(.searchMenuCommands(requestID: id, text: MenuSearchText("save")))
                try await waitUntilMain {
                    let productivity = controller.productivity
                    return [productivity.waitingMenuSearch, productivity.runningMenuSearch]
                        .contains { $0?.requestID == id }
                }
            }
        }
        _ = try await mac.answer(to: searches[19])

        #expect(mac.answeredSearches().count <= 2)
        #expect(mac.answeredSearches().last == searches[19])
    }
}

@MainActor
private struct MenuMac {
    let harness: BiometricUnlockTestHarness
    let menus: FakeMenus
    let observer: FakeFrontmostAppObserver
    let revision: UInt64

    static func start() async throws -> Self {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Save"), FakeItem("Close")])])
        let observer = FakeFrontmostAppObserver()
        observer.front = try FrontApp(processID: FakeMenus.processID, app: app(), opensWebPages: false)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, accessibilityPort: menus)
        )
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        return Self(harness: harness, menus: menus, observer: observer, revision: revision)
    }

    static func app() throws -> MenuApp {
        try MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: "Editor")
    }

    func command(_ title: String) throws -> MenuCommandName {
        try MenuCommandName(app: Self.app().bundleID, path: ["File", title])
    }

    func search(_ word: String) async throws -> MenuSearchOutcome {
        let id = UUID()
        try await send(.searchMenuCommands(requestID: id, text: MenuSearchText(word)))
        return try await answer(to: id)
    }

    func run(_ title: String, revision: UInt64? = nil) async throws -> MenuRunOutcome {
        let id = UUID()
        try await send(.runMenuCommand(
            requestID: id,
            surfaceRevision: revision ?? self.revision,
            command(title)
        ))
        return try await harness.awaitMessage { message in
            if case .menuRunResult(id, let outcome) = message { outcome } else { nil }
        }
    }

    func answer(to id: UUID) async throws -> MenuSearchOutcome {
        try await harness.awaitMessage { message in
            if case .menuSearchAnswer(id, let outcome) = message { outcome } else { nil }
        }
    }

    func messagesOfALift() -> Int {
        harness.capturedWirePayloads().count { (try? ControlMessage.decode($0)) == .device(.letGo) }
    }

    func answeredSearches() -> [UUID] {
        harness.capturedWirePayloads().compactMap {
            if case let .menuSearchAnswer(id, _) = try? ControlMessage.decode($0) { id } else { nil }
        }
    }

    func send(_ message: ControlMessage) async throws {
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
