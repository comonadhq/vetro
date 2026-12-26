import AccessibilityReader
import AppKit
import CapturePipeline
import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("The Switch for Black Screens and a Person at the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostBlackScreensSwitchTests {
    @Test("A person at the Mac gets the picture back, and the Session continues [control:host-black-person]")
    func personGetsThePictureBack() async throws {
        let rig = try await BlackScreensRig.startBlack()
        defer { rig.stop() }
        rig.person.send(.click, from: 700)
        rig.person.send(.move(dx: 39, dy: 0))
        #expect(rig.helper.log == ["start 0", "show"])

        rig.person.send(.click)

        #expect(rig.helper.log == ["start 0", "show", "end"])
        #expect(try await rig.nextMessage() == .state(isOn: false))
        #expect(rig.harness.controller.activeSessionID != nil)
        #expect(try await rig.set(isOn: true).answer == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "show", "end", "start 0", "show"])
    }

    @Test("A person at the Mac wins over a choice of the phone that still waits [control:host-black-person-wins]")
    func personWinsOverAnOpenChoice() async throws {
        let rig = try await BlackScreensRig.startBlack()
        defer { rig.stop() }

        try choose([true], on: rig)
        rig.person.send(.click)

        #expect(try await [rig.nextMessage(), rig.nextMessage()] == [.state(isOn: false), .state(isOn: false)])
        #expect(rig.helper.log == ["start 0", "show", "end"])
    }

    @Test("Of many choices, only the first and the newest one answer [control:host-black-one-waits]")
    func onlyTheNewestChoiceWaits() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }

        try choose((0 ..< 20).map { !$0.isMultiple(of: 2) }, on: rig)

        #expect(try await rig.nextMessage() == .state(isOn: false))
        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(try await rig.messagesUntilPong().isEmpty)
        #expect(rig.helper.log == ["start 0", "show"])
    }

    @Test("A helper that crashes turns the switch of the phone off [control:host-black-crash]")
    func crashTellsThePhone() async throws {
        let rig = try await BlackScreensRig.startBlack()
        defer { rig.stop() }

        rig.helper.lastHold?.crash()

        #expect(try await rig.nextMessage() == .state(isOn: false))
        try await waitUntilMain(timeout: .seconds(20)) { rig.hiddenProcess.processID == nil }
        #expect(!rig.person.isWatching)
    }

    @Test("In View-Only, nothing starts, and the phone cannot turn it on [control:host-black-view-only]")
    func viewOnlyNeverChangesTheScreens() async throws {
        let rig = try await BlackScreensRig.start(isViewOnly: true)
        defer { rig.stop() }

        let on = try await rig.set(isOn: true)

        #expect(on.answer == .refused(requestID: on.request, .noControl))
        #expect(rig.helper.log.isEmpty)
    }

    @Test("View-Only during the start wins [control:host-black-late-view-only]")
    func viewOnlyDuringTheStartWins() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }
        await rig.helper.startGate.arm()
        let request = UUID()
        try await rig.harness.send(.blackScreens(.set(requestID: request, isOn: true)))
        await rig.helper.startGate.awaitEntered()
        await rig.harness.controller.setViewOnly(true)
        await rig.helper.startGate.release()

        #expect(try await rig.nextMessage() == .refused(requestID: request, .noControl))
        #expect(rig.helper.log == ["start 0", "end"])
    }

    @Test("A Mac with no screen of its own shows no line and refuses the switch [control:host-black-no-screen]")
    func macWithNoScreenHasNoEffect() async throws {
        let rig = try await BlackScreensRig.start(hasScreen: false)
        defer { rig.stop() }
        try await waitUntilMain(timeout: .seconds(20)) { rig.helper.log == ["start 0", "show"] }

        #expect(try await rig.messagesUntilPong().isEmpty)
        let on = try await rig.set(isOn: true)
        #expect(on.answer == .refused(requestID: on.request, .noScreen))

        rig.screen.isConnected = true
        await rig.harness.controller.handleSystemDisplaysReconfigured()
        #expect(try await rig.nextMessage() == .state(isOn: true))

        rig.screen.isConnected = false
        await rig.harness.controller.handleSystemDisplaysReconfigured()
        #expect(try await rig.nextMessage() == .state(isOn: false))
        guard case .refused(_, .noScreen) = try await rig.nextMessage() else {
            Issue.record("The phone got no reason")
            return
        }
        #expect(rig.helper.log == ["start 0", "show"])
    }

    @Test("The last choice of the phone wins, also during a start [control:host-black-last-choice]")
    func lastChoiceWins() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }

        try choose([true, false], on: rig)
        let answers = try await [rig.nextMessage(), rig.nextMessage()]
        #expect(answers == [.state(isOn: false), .state(isOn: false)])
        #expect(rig.helper.log.isEmpty)

        await rig.helper.startGate.arm()
        try choose([true], on: rig)
        await rig.helper.startGate.awaitEntered()
        try choose([false, true], on: rig)
        await rig.helper.startGate.release()
        while try await rig.nextMessage() != .state(isOn: true) {}
        #expect(rig.helper.log == ["start 0", "end", "start 0", "show"])
    }

    @Test("Without its setting, a Session starts with normal screens [control:host-black-setting]")
    func settingIsOffAtFirstAndStays() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }
        #expect(try await rig.messagesUntilPong().isEmpty)
        #expect(rig.helper.log.isEmpty)

        try withPrivateTestDefaults(prefix: "settings-launch") { defaults in
            #expect(!HostSharingState(settings: HostSharingSettings(defaults: defaults)).startsWithBlackScreens)
            HostSharingSettings(defaults: defaults).setStartsWithBlackScreens(true)
            #expect(HostSharingState(settings: HostSharingSettings(defaults: defaults)).startsWithBlackScreens)
        }
    }

    @Test("A phone with no feature bit 20 gets no message, and the screens are black [control:host-black-older-phone]")
    func olderPhoneGetsNoMessage() async throws {
        let rig = try await BlackScreensRig.start(phoneFeatures: .v1Baseline.subtracting(.blackScreens))
        defer { rig.stop() }
        try await waitUntilMain(timeout: .seconds(20)) { rig.helper.log == ["start 0", "show"] }
        rig.person.send(.scroll)

        #expect(rig.helper.log == ["start 0", "show", "end"])
        #expect(try await rig.messagesUntilPong().isEmpty)
    }

    @Test("Only the saved key of the owner turns the function on [control:host-black-gate]")
    func onlyTheKeyTurnsTheFunctionOn() async throws {
        let helper = URL(filePath: "/usr/bin/true")
        try withPrivateTestDefaults(prefix: "settings-launch") { defaults in
            #expect(HostAppBootstrap.makeBlackScreens(defaults: defaults, helperURL: helper) == nil)
            defaults.set(true, forKey: "uk.co.comonad.vetro.host.blackScreens")
            #expect(HostAppBootstrap.makeBlackScreens(defaults: defaults, helperURL: helper) != nil)
            #expect(HostAppBootstrap.makeBlackScreens(defaults: defaults, helperURL: nil) == nil)
        }

        let plain = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await plain.stop() } }
        let offered = try await plain.awaitMessage { message in
            if case let .welcome(welcome) = message { welcome.features } else { nil }
        }
        #expect(!offered.contains(.blackScreens))
        #expect(HostSettingsPane.search("black", leavingOut: plain.controller.missingFunctions)
            == .noMatch("No Results for “black”"))
        let rig = try await BlackScreensRig.start()
        defer { rig.stop() }
        #expect(HostSettingsPane.search("black", leavingOut: rig.harness.controller.missingFunctions)
            == .found(panes: [], functions: [.blackScreens]))
    }

    @Test("The windows of the helper are neither in front nor above a window [control:host-black-windows]")
    func helperIsNeitherInFrontNorAbove() async throws {
        let hidden = HiddenProcess()
        let coordinator = CaptureSessionCoordinator(
            captureSource: CountingDisplayCaptureSource(displays: []),
            hiddenProcess: hidden
        )
        let own = NSRunningApplication.current
        let observer = SystemFrontmostApplicationObserver(hiddenProcess: hidden) { own }
        let checker = SystemWindowGeometryChecker(hiddenProcess: hidden)
        let windows = [window(1, of: own.processIdentifier), window(2, of: 420)]

        #expect(observer.frontmostProcessID == own.processIdentifier)
        #expect(checker.shown(windows) == windows)
        try await coordinator.hide(own.processIdentifier)
        #expect(observer.frontmostProcessID == nil)
        #expect(observer.frontmostBundleID == nil)
        #expect(checker.shown(windows) == [windows[1]])
    }

    @Test("Ask looks through the windows of the helper [control:host-ask-black-windows]")
    func askLooksThroughTheHelper() async throws {
        let hidden = HiddenProcess()
        let coordinator = CaptureSessionCoordinator(
            captureSource: CountingDisplayCaptureSource(displays: []),
            hiddenProcess: hidden
        )
        let services = HostAppBootstrap.makeProductivityServices(hiding: hidden)
        let port = try #require(services.accessibilityPort as? SystemAccessibilityPort)

        #expect(!port.leavesOut(420))
        try await coordinator.hide(420)
        #expect(port.leavesOut(420))
    }

    private func choose(_ choices: [Bool], on rig: BlackScreensRig) throws {
        let controller = rig.harness.controller
        let session = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        for isOn in choices {
            controller.handleBlackScreensMessage(.set(requestID: UUID(), isOn: isOn), sessionID: session, on: host)
        }
    }

    private func window(_ windowID: UInt32, of processID: Int32) -> SystemWindowSnapshot {
        SystemWindowSnapshot(windowID: windowID, ownerPID: processID, layer: 1501, bounds: .infinite)
    }
}

@Suite("A Person at the Mac")
struct PersonAtTheMacRuleTests {
    @Test("A key, a click and a scroll of a person count at once [control:person-at-once]", arguments: [
        (LocalMacEvent.Kind.key(code: 0, letter: "a", holdsControlAndCommand: false), true),
        (.key(code: 0, letter: "a", holdsControlAndCommand: true), true),
        (.key(code: 12, letter: "q", holdsControlAndCommand: false), true),
        (.key(code: 12, letter: "й", holdsControlAndCommand: true), false),
        (.key(code: 0, letter: "q", holdsControlAndCommand: true), false),
        (.click, true),
        (.scroll, true)
    ])
    func personCountsAtOnce(kind: LocalMacEvent.Kind, isPerson: Bool) {
        var rule = PersonAtTheMacRule()
        let ofAPerson = rule.isPerson(LocalMacEvent(kind: kind, sourceProcessID: 0, seconds: 5))
        let ofAnApp = rule.isPerson(LocalMacEvent(kind: kind, sourceProcessID: 700, seconds: 5))
        #expect([ofAPerson, ofAnApp] == [isPerson, false])
    }

    @Test("A move counts only after 40 points in one second [control:person-moves]")
    func moveCountsAfterFortyPoints() {
        #expect(!isPerson([Move(dx: 39)]))
        #expect(isPerson([Move(dx: 40)]))
        #expect(isPerson([Move(dy: 24), Move(dx: 32, seconds: 0.9)]))
        #expect(!isPerson([Move(dx: 24), Move(dx: 24, seconds: 1)]))
        #expect(!isPerson((0 ..< 400).map { Move(dx: 30, seconds: Double($0)) }))
        #expect(!isPerson((0 ..< 400).map { Move(dx: $0.isMultiple(of: 2) ? 20 : -20, seconds: Double($0) / 100) }))
        #expect(!isPerson([Move(dx: 300)], from: 700))
    }

    private struct Move {
        var dx = 0.0
        var dy = 0.0
        var seconds = 0.0
    }

    private func isPerson(_ moves: [Move], from processID: Int64 = 0) -> Bool {
        var rule = PersonAtTheMacRule()
        return moves.contains { move in
            rule.isPerson(LocalMacEvent(
                kind: .move(dx: move.dx, dy: move.dy),
                sourceProcessID: processID,
                seconds: move.seconds
            ))
        }
    }
}
