import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Vetro says why it cannot listen", .serialized, .timeLimit(.minutes(1)))
struct DesktopTargetTests {
    private let suite = DesktopAskTests()

    enum Place: CaseIterable {
        case lock, password, viewOnly, noWindow, terminal, settings, excluded, noAccess, oneApp

        var expected: (text: String, way: DesktopWayOut?) {
            switch self {
            case .lock: ("This Mac is locked. Unlock it, then talk.", nil)
            case .password: ("Voice is off while a password field is open. Close it, then talk.", nil)
            case .viewOnly: ("View-Only is on, so Vetro changes nothing on this Mac.", .settings(.viewOnly))
            case .noWindow: ("Click a window of the app that you want to use, then talk.", nil)
            case .terminal: ("Vetro doesn’t work in Terminal. Click another window, then talk.", nil)
            case .settings: ("Vetro doesn’t work in System Settings. Click another window, then talk.", nil)
            case .excluded: ("You told Vetro to skip Letter.", .skippedApps)
            case .noAccess: ("Vetro needs Accessibility to find buttons.", .access(.accessibility))
            case .oneApp: ("Vetro may not control Letter. Allow it in Accessibility.", .access(.accessibility))
            }
        }
    }

    private func front(_ name: String, _ identifier: String) throws -> FrontApp {
        try FrontApp(
            processID: 77, app: MenuApp(bundleID: FrontmostAppBundleID(identifier), name: name), opensWebPages: false
        )
    }

    private func makeMac(at place: Place) throws -> HostSessionController {
        let access = MutableAccessibilityChecker(trusted: true, chosenApps: place == .oneApp ? [] : nil)
        let mac = try suite.makeMac(access: access)
        mac.turnAsk(true)
        switch place {
        case .lock: suite.power.setScreenLocked(true)
        case .password: suite.power.setSecureEventInputEnabled(true)
        case .viewOnly: mac.isViewOnly = true
        case .noWindow: suite.front.front = nil
        case .terminal: suite.front.front = try front("Terminal", "com.apple.Terminal")
        case .settings: suite.front.front = try front("System Settings", "com.apple.systempreferences")
        case .excluded: mac.ask.services.preferences.blocked = ["com.example.letter": "Letter"]
        case .noAccess: access.setTrusted(false)
        case .oneApp: break
        }
        return mac
    }

    @Test(
        "A click on the microphone opens nothing and says the reason with its way out [control:desktop-target-reason]",
        arguments: Place.allCases
    )
    func reason(at place: Place) async throws {
        let mac = try makeMac(at: place)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in backend }
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.availableTarget(on: mac) == nil && !desktop.isListening)
        #expect(backend.totalStarts == 0)
        guard case let .blocked(block) = desktop.talk.notice else {
            Issue.record("No reason for \(place), found \(String(describing: desktop.talk.notice))")
            return
        }
        #expect(block.text == place.expected.text)
        #expect(block.way == place.expected.way)
        #expect(desktop.talk.notice?.text == place.expected.text)
    }

    @Test("The reason follows the window in front, and a usable window offers Talk [control:desktop-target-follows]")
    func reasonFollows() async throws {
        let mac = try makeMac(at: .terminal)
        let letter = try front("Letter", "com.example.letter")
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in backend }
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.talk.notice == .blocked(.protected("Terminal")))
        suite.front.front = nil
        _ = desktop.refreshDraft(on: mac)
        #expect(desktop.talk.notice == .blocked(.noWindow))
        suite.front.front = letter
        _ = desktop.refreshDraft(on: mac)
        #expect(desktop.talk.notice == .ready && !desktop.isListening && backend.totalStarts == 0)
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.notice == nil)
    }

    @Test("With no window in front, listening waits, and a click turns it off [control:desktop-target-off]")
    func offWithNoWindow() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        suite.front.front = nil
        try await suite.waitUntil { desktop.talk.notice == .blocked(.noWindow) }
        #expect(desktop.talk.isOn && desktop.stage == .held && !desktop.talk.ear.isRecording)
        await desktop.pressMicrophone(on: mac)
        #expect(!desktop.talk.isOn && desktop.talk.notice == nil)
    }

    @Test(
        "An app that Vetro must skip ends listening, and only a click starts it again [control:desktop-target-ends]",
        arguments: [Place.terminal, .settings, .excluded]
    )
    func endsInSkippedApp(_ place: Place) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let letter = suite.front.front
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        switch place {
        case .terminal: suite.front.front = try front("Terminal", "com.apple.Terminal")
        case .settings: suite.front.front = try front("System Settings", "com.apple.systempreferences")
        default: mac.ask.services.preferences.blocked = ["com.example.letter": "Letter"]
        }
        try await suite.waitUntil { !desktop.talk.ear.isRecording && desktop.talk.notice != nil }
        #expect(desktop.talk.notice?.text == place.expected.text)
        (suite.front.front, mac.ask.services.preferences.blocked) = (letter, [:])
        _ = desktop.refreshDraft(on: mac)
        try await Task.sleep(for: .milliseconds(200))
        #expect(desktop.talk.notice == .ready && !desktop.isListening && backend.totalStarts == 1)
    }

    enum GivingUp: CaseIterable { case fold, close, stop }
    enum Waiting: CaseIterable { case speechFile, lastApp }

    @Test(
        "Fold, Hide and Stop before the microphone is open keep it closed [control:desktop-mic-wish]",
        arguments: GivingUp.allCases, Waiting.allCases
    )
    func givesUp(_ way: GivingUp, while waiting: Waiting) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let backend = FakeDictationBackend()
        let services = mac.ask.services
        services.preferences.speech.openInput = { _ in backend }
        let desktop = services.desktop
        services.panel.show(mac)
        defer { services.closeDesktop() }
        var gaveUp = false
        let giveUp = {
            gaveUp = true
            switch way {
            case .fold: services.panel.fold()
            case .close: services.panel.close()
            case .stop: services.stopListening()
            }
        }
        let letter = suite.front.front
        switch waiting {
        case .speechFile:
            services.preferences.speech.language.availability = { locale in
                giveUp()
                return .ready(locale.identifier(.bcp47))
            }
        case .lastApp:
            suite.front.front = nil
            suite.front.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
            let apps = [SwitchableApp(processID: 51, bundleID: "com.example.letter", hasWindow: true)]
            mac.fieldLeave.appSwitch = AppSwitch(openApps: { apps }, bringToFront: { _ in
                giveUp()
                self.suite.front.front = letter
            })
        }
        await desktop.talkNow(on: mac)
        try await Task.sleep(for: .milliseconds(200))
        #expect(gaveUp && backend.totalStarts == 0 && !desktop.isListening)
        services.preferences.speech.language.availability = { .ready($0.identifier(.bcp47)) }
        suite.front.front = letter
        await desktop.talkNow(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
    }

    @Test("With Vetro in front, Talk goes back to the last app and listens there [control:desktop-target-return]")
    func goesBack() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let letter = suite.front.front
        suite.front.front = nil
        suite.front.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
        let apps = [
            SwitchableApp(processID: 50, bundleID: "com.apple.Terminal", hasWindow: true),
            SwitchableApp(processID: 51, bundleID: "com.example.letter", hasWindow: true)
        ]
        var broughtToFront: [Int32] = []
        mac.fieldLeave.appSwitch = AppSwitch(openApps: { apps }, bringToFront: { process in
            broughtToFront.append(process)
            self.suite.front.front = letter
            self.suite.front.frontmostProcessID = process
        })
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        mac.ask.services.preferences.speech.openInput = { _ in FakeDictationBackend() }
        await desktop.pressMicrophone(on: mac)
        #expect(broughtToFront == [51])
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.notice == nil)
    }

    @Test(
        "Talk brings forward no app that Vetro must skip [control:desktop-target-skip]",
        arguments: [Place.excluded, .oneApp], [true, false]
    )
    func skipsToAUsableApp(_ place: Place, hasUsableApp: Bool) async throws {
        let access = MutableAccessibilityChecker(
            trusted: true, chosenApps: place == .oneApp ? ["com.example.letter"] : nil
        )
        let mac = try suite.makeMac(access: access)
        mac.turnAsk(true)
        if place == .excluded { mac.ask.services.preferences.blocked = ["com.example.diary": "Diary"] }
        let letter = suite.front.front
        suite.front.front = nil
        suite.front.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
        let diary = SwitchableApp(processID: 50, bundleID: "com.example.diary", hasWindow: true)
        let usable = SwitchableApp(processID: 51, bundleID: "com.example.letter", hasWindow: true)
        var broughtToFront: [Int32] = []
        mac.fieldLeave.appSwitch = AppSwitch(
            openApps: { hasUsableApp ? [diary, usable] : [diary] },
            bringToFront: { process in
                broughtToFront.append(process)
                self.suite.front.front = letter
                self.suite.front.frontmostProcessID = process
            }
        )
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        mac.ask.services.preferences.speech.openInput = { _ in FakeDictationBackend() }
        await desktop.pressMicrophone(on: mac)
        let expected: [Int32] = hasUsableApp ? [51] : []
        #expect(broughtToFront == expected && desktop.talk.isOn == hasUsableApp)
        #expect(hasUsableApp ? desktop.talk.notice == nil : desktop.talk.notice == .blocked(.noWindow))
    }

    enum Release: CaseIterable { case atOnce, onTheWay }

    @Test(
        "A lift before the microphone is open keeps it closed [control:desktop-hold-release]",
        arguments: Release.allCases
    )
    func earlyRelease(_ release: Release) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.listening = .hold
        let backend = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in backend }
        let letter = suite.front.front
        suite.front.front = nil
        suite.front.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
        let desktop = mac.ask.services.desktop
        defer { desktop.draft.clear() }
        var isOnTheWay = false
        let apps = [SwitchableApp(processID: 51, bundleID: "com.example.letter", hasWindow: true)]
        mac.fieldLeave.appSwitch = AppSwitch(openApps: { apps }, bringToFront: { _ in
            isOnTheWay = true
            if release == .onTheWay { desktop.releaseMicrophone() }
            self.suite.front.front = letter
        })
        desktop.holdMicrophone(on: mac)
        if release == .atOnce { desktop.releaseMicrophone() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(isOnTheWay == (release == .onTheWay))
        #expect(backend.totalStarts == 0 && !desktop.isListening)
        suite.front.front = letter
        desktop.holdMicrophone(on: mac)
        try await suite.waitUntil { desktop.draft.phase == .listening }
        desktop.releaseMicrophone()
        try await suite.waitUntil { !desktop.isListening }
    }
}

extension DesktopTargetTests {
    @Test(
        "Talk brings forward no app that has no window [control:desktop-target-window]", arguments: [true, false]
    )
    func needsAWindow(hasWindow: Bool) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let finder = try front("Finder", NextApp.finder)
        suite.front.front = nil
        suite.front.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
        let app = SwitchableApp(processID: finder.processID, bundleID: NextApp.finder, hasWindow: hasWindow)
        var broughtToFront: [Int32] = []
        mac.fieldLeave.appSwitch = AppSwitch(openApps: { [app] }, bringToFront: { process in
            broughtToFront.append(process)
            self.suite.front.front = finder
            self.suite.front.frontmostProcessID = process
        })
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        mac.ask.services.preferences.speech.openInput = { _ in FakeDictationBackend() }
        await desktop.pressMicrophone(on: mac)
        let expected: [Int32] = hasWindow ? [finder.processID] : []
        #expect(broughtToFront == expected && desktop.talk.isOn == hasWindow)
        #expect(hasWindow ? desktop.talk.notice == nil : desktop.talk.notice == .blocked(.noWindow))
    }
}
