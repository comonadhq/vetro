import AppKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host setup")
@MainActor
struct HostSetupTests {
    @Test("Show the Code saves sharing, and a later launch comes back to the code [control:host-setup-code]")
    func showTheCodeSavesSharing() async throws {
        try await withPrivateTestDefaults(prefix: "setup") { defaults in
            let host = makeSetupHost(settings: HostSharingSettings(defaults: defaults))
            host.saveOpenSetup()
            #expect(host.setupPage == .explainCode)
            #expect(host.sharing.settings.wish == .notSet)

            await host.showCodeInSetup()

            #expect(host.setupPage == .scan)
            let next = makeSetupHost(settings: HostSharingSettings(defaults: defaults))
            #expect(next.sharing.setup.isOpen)
            #expect(next.setupPage == .scan)
            await host.stopHosting()
        }
    }

    @Test("Done ends the setup for each later launch, and a stop by the owner stays off [control:host-setup-done]")
    func doneEndsTheSetup() async throws {
        try await withPrivateTestDefaults(prefix: "setup") { defaults in
            let host = makeSetupHost(settings: HostSharingSettings(defaults: defaults))
            host.saveOpenSetup()
            host.sharing.devices = .loaded(count: 1)
            #expect(host.setupPage == .homeAndAway)

            await host.finishSetup()

            #expect(host.setupPage == nil)
            #expect(host.sharing.settings.wish == .on)
            #expect(!makeSetupHost(settings: HostSharingSettings(defaults: defaults)).sharing.setup.isOpen)
            await host.stopHosting()

            let stopped = makeSetupHost(settings: .inMemory(wish: .off))
            stopped.sharing.setup.isOpen = true
            await stopped.finishSetup()
            #expect(stopped.sharing.settings.wish == .off)
        }
    }

    @Test("A skipped permission stays skipped, and Allow It Now brings its page back [control:host-setup-skip]")
    func skippedPermissionIsSaved() async throws {
        try await withPrivateTestDefaults(prefix: "setup") { defaults in
            let settings = HostSharingSettings(defaults: defaults)
            let host = makeSetupHost(settings: settings, hasScreen: false, hasControl: false)
            await host.recheckPermissions()
            #expect(host.setupPage == .showScreen(.switchOff(.notAsked)))
            host.skipInSetup(.screenRecording)
            #expect(host.setupPage == .allowControl(.notAsked))
            host.skipInSetup(.accessibility)
            #expect(host.setupPage == .explainCode)
            #expect(!host.sharing.settings.isViewOnly)

            let next = makeSetupHost(settings: settings, hasScreen: false, hasControl: false)
            await next.recheckPermissions()
            #expect(next.setupPage == .explainCode)
            next.returnInSetup(to: .screenRecording)
            #expect(next.setupPage == .showScreen(.switchOff(.notAsked)))
        }
    }

    @Test("The first click only asks macOS, and a later click opens the list [control:host-setup-ask-order]")
    func firstClickOnlyAsksForTheScreen() async {
        let asked = PermissionRecorder(hasScreen: false, asksPerApp: true)
        let host = makeSetupHost(settings: .inMemory(), recorder: asked)
        await host.recheckPermissions()
        #expect(asked.steps.isEmpty)

        host.openSystemSettings(for: .screenRecording)
        #expect(asked.steps == [.asked(.screenRecording)])
        #expect(host.setupPage == .showScreen(.switchOff(.asked)))
        var asides = 0
        host.sharing.setup.services.stepAside = { asides += 1 }
        host.openSystemSettings(for: .screenRecording)
        #expect(asked.steps.last == .opened("Privacy_ScreenCapture"))
        #expect(asides == 1)

        host.skipInSetup(.screenRecording)
        #expect(host.setupPage == .allowControl(.notAsked))
        host.openSystemSettings(for: .accessibility)
        #expect(Array(asked.steps.suffix(2)) == [.asked(.accessibility), .opened("Privacy_Accessibility")])
        #expect(host.setupPage == .allowControl(.asked))
    }

    @Test("A look asks nothing, and a new start tells that one restart is left [control:host-setup-live-check]")
    func lookFindsTheSwitch() async {
        let asked = PermissionRecorder(hasScreen: false, asksPerApp: true)
        let host = makeSetupHost(settings: .inMemory(), recorder: asked)
        let newStarts = Mutex(0)
        host.sharing.setup.services.readScreenAccessInANewStart = {
            newStarts.withLock { $0 += 1 }
            return true
        }
        await host.recheckPermissions()
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(newStarts.withLock { $0 } == 0)

        host.openSystemSettings(for: .screenRecording)
        await host.lookAtPermissions(alsoInANewStart: false)
        #expect(newStarts.withLock { $0 } == 0)
        await host.lookAtPermissions(alsoInANewStart: true)

        #expect(host.setupPage == .showScreen(.switchOff(.allowedAfterRestart)))
        #expect(asked.steps == [.asked(.screenRecording)])
        host.sharing.screen = .switchOff(.asked)
        host.skipInSetup(.screenRecording)
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(newStarts.withLock { $0 } == 1)
        host.sharing.screen = .switchOff(.allowedAfterRestart)
        var restarts = 0
        host.sharing.setup.services.reopen = {
            restarts += 1
            return true
        }
        host.openSystemSettings(for: .screenRecording)
        #expect(restarts == 1)
    }

    @Test("The screen step ends only after a picture worked [control:host-setup-screen-check]")
    func screenStepNeedsAPicture() async {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.sharing.devices = .loaded(count: 0)
        await host.recheckPermissions()
        #expect(host.setupPage == .showScreen(.switchOn))
        #expect(hostSetupStepState(.showScreen, for: host.setupFacts) == .now)

        host.sharing.screenServices = HostScreenServices(check: ScreenAccessCheck { .refused })
        await host.checkScreen()
        #expect(host.setupPage == .showScreen(.refused))

        host.sharing.screenServices = HostScreenServices(check: ScreenAccessCheck { .worked })
        await host.checkScreen()
        #expect(host.setupPage == .explainCode)
        #expect(hostSetupStepState(.showScreen, for: host.setupFacts) == .done)
    }

    @Test("A skipped screen step with no picture has a way back [control:host-setup-skipped-check]", arguments: [
        (HostScreenAccess.switchOn, "Check It Now"),
        (.refused, "Allow It Now")
    ])
    func skippedStepHasAWayBack(access: HostScreenAccess, action: String) throws {
        let host = makeSetupHost(settings: .inMemory())
        host.sharing.screen = access
        host.skipInSetup(.screenRecording)
        #expect(host.setupPage == .explainCode)

        let text = try visibleText(
            of: HostSetupView(controller: host, lifecycleStore: makeTestLifecycleStore()),
            expecting: [action]
        )
        #expect(text.contains(action), "\(text)")
        host.returnInSetup(to: .screenRecording)
        #expect(host.setupPage == .showScreen(access))
    }

    @Test("The rail and the page show each state of the setup [control:host-setup-texts]", arguments: [
        (HostScreenAccess.switchOff(.notAsked), "Allow Screen Recording"),
        (.switchOff(.asked), "Open the List"),
        (.switchOff(.allowedAfterRestart), "Restart Vetro"),
        (.switchOn, "Check the Screen"),
        (.refused, "Ask Again")
    ])
    func windowShowsOneButton(access: HostScreenAccess, button: String) throws {
        let host = makeSetupHost(settings: .inMemory(), hasScreen: access.permission == .allowed || access == .refused)
        host.sharing.screen = access
        let words = ["Set Up Vetro", "Show your screen", "Let your phone control it", "Scan the code", button]

        let text = try visibleText(
            of: HostSetupView(controller: host, lifecycleStore: makeTestLifecycleStore()),
            expecting: words
        )

        for word in words {
            #expect(text.contains(word), "\(text)")
        }
        #expect(text.lacks("Pair Device"))
    }

    @Test("The page before the warning says what Vetro does, and softens nothing [control:host-setup-warning]")
    func warningStaysTheWarningOfMacOS() async throws {
        let asked = PermissionRecorder(hasScreen: true, asksPerApp: true)
        let host = makeSetupHost(settings: .inMemory(), recorder: asked)
        await host.recheckPermissions()
        host.sharing.screen = .works(.sample)
        let words = ["macOS shows a strong warning next.", "click and type for the phones you pair"]

        let text = try visibleText(
            of: HostSetupView(controller: host, lifecycleStore: makeTestLifecycleStore()),
            expecting: words
        )

        #expect(words.allSatisfy { text.contains($0) }, "\(text)")
        for word in ["ignore", "safe", "harmless", "every app"] {
            #expect(text.lacks(word), "\(text)")
        }
    }

    @Test("A phone that connects before the setup can lose its control there [control:host-setup-view-only]")
    func setupShowsViewOnlyWhileTheMacShares() async throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        await host.recheckPermissions()
        func setupText() throws -> VisibleText {
            try visibleText(
                of: HostSetupView(controller: host, lifecycleStore: makeTestLifecycleStore()),
                expecting: ["Set Up Vetro", HostFunction.viewOnly.title]
            )
        }
        #expect(try setupText().lacks(HostFunction.viewOnly.title))

        try await host.startHosting(port: 0)

        #expect(host.sharing.wish == .notSet)
        #expect(try setupText().contains(HostFunction.viewOnly.title))
        await host.stopHosting()
    }

    @Test("A closed setup window ends the code and its listener, and the setup stays open [control:host-setup-close]")
    func closedWindowEndsTheCode() async {
        let host = makeSetupHost(settings: .inMemory())
        host.saveOpenSetup()
        await host.startManagingSharing(networkPaths: NoNetworkUpdates())
        defer { Task { await host.shutdownForTermination() } }
        await host.beginSharingSetupWork(.pairing)
        await host.showCodeInSetup()
        #expect(host.isHosting)

        #expect(host.setupOwnsPairing)

        await host.setupWindowDidClose()

        #expect(!host.isHosting)
        #expect(host.activePairingOffer == nil)
        #expect(host.setupPage == .scan)
    }

    @Test("After the setup, the window still starts with the status line [control:host-status-window]")
    func windowStartsWithTheStatusLineAfterTheSetup() throws {
        let window = HostSettingsView(
            controller: makeRemoteSetupHost(hostTailnet: nil, sharingSettings: .inMemory(wish: .off)),
            lifecycleStore: makeTestLifecycleStore(),
            route: .constant(HostSettingsRoute(pane: .general))
        )
        let text = try visibleText(
            of: window.frame(width: 880, height: 680).frame(width: 240, alignment: .leading),
            size: CGSize(width: 240, height: 680),
            expecting: ["A phone can’t connect", "Start Sharing"]
        )

        #expect(text.starts(with: "A phone can’t connect"), "\(text)")
    }

    @Test("The setup window comes at each launch and each second open, until Done [control:host-setup-window]")
    func setupWindowComesBackUntilDone() async throws {
        func window(_ id: (NSWindow) -> Bool) -> NSWindow? {
            NSApplication.shared.windows.first { $0.isVisible && id($0) }
        }
        let isSetup: (NSWindow) -> Bool = { $0.title == "Set Up Vetro" }
        let isSettings: (NSWindow) -> Bool = {
            $0.identifier?.rawValue.hasPrefix(HostSettingsView.windowID) == true
        }
        let policy = NSApplication.shared.activationPolicy()
        defer { NSApplication.shared.setActivationPolicy(policy) }
        let host = makeSetupHost(settings: .inMemory())
        let store = makeTestLifecycleStore()
        let delegate = HostApplicationDelegate()
        delegate.environment = [:]
        delegate.signInFolderParent = FileManager.default.temporaryDirectory
            .appending(path: "vetro-launch-\(UUID().uuidString)")
        delegate.lifecycleStore = store
        delegate.controller = host
        #expect(window(isSetup) == nil)

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        #expect(window(isSetup) != nil)
        #expect(host.sharing.settings.setupProgress == .open)
        #expect(NSApplication.shared.activationPolicy() == .regular)

        window(isSetup)?.close()
        #expect(window(isSetup) == nil)
        #expect(!delegate.applicationShouldHandleReopen(.shared, hasVisibleWindows: false))
        #expect(window(isSetup) != nil)

        await host.finishSetup()
        try await waitUntilMain { window(isSetup) == nil }
        #expect(!delegate.applicationShouldHandleReopen(.shared, hasVisibleWindows: false))
        #expect(window(isSetup) == nil)
        try await waitUntilMain { window(isSettings) != nil }
        window(isSettings)?.close()
        await host.shutdownForTermination()
    }

    @Test("An open setup comes back by itself, and Settings stays closed [control:host-setup-return]")
    func openSetupComesBackByItself() {
        let settings = HostSharingSettings.inMemory()
        let controller = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            screenRecordingChecker: StubScreenRecordingChecker(granted: false)
        )
        controller.saveOpenSetup()
        controller.openSystemSettings(for: .screenRecording)

        #expect(settings.returnPlace == nil)
        #expect(settings.hasAskedForScreen)
        #expect(HostAppBootstrap.takeRouteAtLaunch(from: settings, hasScreen: true) == nil)
        #expect(HostSharingState(settings: settings).setup.isOpen)
    }

    private func makeSetupHost(
        settings: HostSharingSettings,
        hasScreen: Bool = true,
        hasControl: Bool = true
    ) -> HostSessionController {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            accessibilityChecker: StubAccessibilityChecker(trusted: hasControl),
            screenRecordingChecker: StubScreenRecordingChecker(granted: hasScreen)
        )
        host.sharing.devices = .loaded(count: 0)
        host.sharing.screen = hasScreen ? .works(.sample) : .switchOff(.notAsked)
        host.accessibilityPermission = hasControl ? .allowed : .notAllowed
        return host
    }

    private func makeSetupHost(settings: HostSharingSettings, recorder: PermissionRecorder) -> HostSessionController {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            openURL: { recorder.record(.opened($0.query() ?? "")) },
            accessibilityChecker: recorder,
            screenRecordingChecker: recorder
        )
        host.sharing.devices = .loaded(count: 0)
        return host
    }
}

extension HostSetupTests {
    @Test("A permission that goes off again ends the wait for a restart [control:host-setup-grant-back]")
    func revokedPermissionEndsTheWaitForARestart() async {
        let asked = PermissionRecorder(hasScreen: false, asksPerApp: true)
        let host = makeSetupHost(settings: .inMemory(), recorder: asked)
        let answer = Mutex<Bool?>(true)
        host.sharing.setup.services.readScreenAccessInANewStart = { answer.withLock(\.self) }
        await host.recheckPermissions()
        host.openSystemSettings(for: .screenRecording)
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(host.setupPage == .showScreen(.switchOff(.allowedAfterRestart)))

        answer.withLock { $0 = nil }
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(host.setupPage == .showScreen(.switchOff(.allowedAfterRestart)))

        answer.withLock { $0 = false }
        await host.lookAtPermissions(alsoInANewStart: true)
        #expect(host.setupPage == .showScreen(.switchOff(.asked)))
    }

    @Test("The window goes to the right edge while System Settings is open [control:host-setup-place]")
    func windowStaysBesideSystemSettings() {
        let visible = NSRect(x: 0, y: 40, width: 1470, height: 880)
        let window = NSSize(width: 780, height: 560)
        #expect(setupWindowOrigin(window: window, visible: visible, isBesideSettings: false) == NSPoint(x: 345, y: 200))
        #expect(setupWindowOrigin(window: window, visible: visible, isBesideSettings: true) == NSPoint(x: 690, y: 200))
        let small = NSRect(x: 100, y: 0, width: 700, height: 500)
        #expect(setupWindowOrigin(window: window, visible: small, isBesideSettings: true) == NSPoint(x: 100, y: 0))
    }
}
