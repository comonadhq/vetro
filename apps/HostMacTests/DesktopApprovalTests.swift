import AskEngine
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    func makeFreeMac(
        model: (any AskModel)? = nil,
        menus: FakeMenus? = nil,
        applications: DesktopApplications? = nil,
        voiceprints: (any VoiceprintStore)? = nil
    ) throws -> HostSessionController {
        let noApps = DesktopApplications(running: { [] }, activate: { _, _ in false }, isFrontmost: { _ in true })
        let mac = try makeMac(
            model: model, menus: menus, applications: applications ?? noApps, voiceprints: voiceprints
        )
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        return mac
    }

    func turnsPages(withSearch: Bool = false) {
        let page: @Sendable (Int) -> FakePart = { number in
            let y = CGFloat(number * 60)
            let search = FakePart(
                role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: y + 30, width: 90, height: 20)
            )
            return .window("Page \(number)", [
                .button("Next Page").placed(x: 100, y: y), .button("Page \(number)").placed(x: 200, y: y)
            ] + (withSearch ? [search] : []))
        }
        windows.show([page(1)])
        windows.state.withLock { state in
            state.afterPress = { [windows] in windows.changeFirst([page(windows.pressed.count + 1)]) }
        }
    }

    private static let search = FakePart(
        role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 240, width: 90, height: 20)
    )

    @Test("Each step needs an approval until the person changes that [control:desktop-approval-default]")
    func approvalDefault() async throws {
        let name = "vetro-approval-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DesktopPreferences(defaults).approval == .every)
        DesktopPreferences(defaults).approval = .destructive
        #expect(DesktopPreferences(defaults).approval == .destructive)
        defaults.set("everything", forKey: "uk.co.comonad.vetro.host.desktop.approval")
        #expect(DesktopPreferences(defaults).approval == .every)
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Click Preview", on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty)
    }

    @Test("Steps that the person can take back run in a row with no click [control:desktop-approval-free]", arguments: [
        true, false
    ])
    func freeSteps(spoken: Bool) async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages(withSearch: true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let request = "Next Page then Next Page then type “tea” into Search"
        if spoken {
            await desktop.take(utterance: request, on: mac)
        } else {
            desktop.words = request
            await desktop.find(on: mac, trusted: true)
        }
        #expect(windows.pressed == ["Next Page", "Next Page"], "\(desktop.phase)")
        #expect(windows.state.withLock { $0.typed } == ["Search: tea"], "\(desktop.phase) \(desktop.remaining)")
        #expect(desktop.phase == .ended(.done) && desktop.remaining.isEmpty)
    }

    @Test("A step that can lose work or that Vetro does not know still waits [control:desktop-approval-asks]")
    func lastingSteps() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Close").placed(x: 100, y: 100), .button("Archive").placed(x: 200, y: 100),
            .button("Delete").placed(x: 300, y: 100)
        ])])
        desktop.words = "Close"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval, "\(desktop.phase)")
        await desktop.take(utterance: "yes", on: mac)
        #expect(desktop.talk.notice == .approveByHand && windows.pressed.isEmpty)
        desktop.reset()
        mac.ask.services.preferences.advanced = true
        for name in ["Archive", "Delete"] {
            desktop.words = name
            await desktop.find(on: mac, trusted: true)
            guard case let .show(control, _) = desktop.phase else {
                Issue.record("Expected to point at \(name), found \(desktop.phase)")
                return
            }
            desktop.offerPress(control, on: mac)
            await desktop.proceed(on: mac)
            #expect(desktop.awaitsApproval == (name == "Archive"))
            desktop.reset()
        }
        #expect(windows.pressed.isEmpty)
        desktop.words = "Move Q3 receipts into a folder called Finance"
        await desktop.find(on: mac, trusted: true)
        await desktop.proceed(on: mac)
        #expect(desktop.phase == .files)
    }

    @Test("Text in a web page and a link of a page wait for the person [control:desktop-approval-page]")
    func pageSteps() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Results", [FakePart(role: "AXWebArea", parts: [
            Self.search, FakePart(role: "AXLink", title: "First result").placed(x: 10, y: 70)
        ])])])
        windows.state.withLock { $0.link = URL(string: "https://example.org/remove?item=1") }
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Safari"), name: "Safari"),
            opensWebPages: true
        )
        desktop.words = "Type “tea” into Search"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && desktop.reviewedText == "tea", "\(desktop.phase)")
        desktop.reset()
        desktop.words = "Review the results"
        await desktop.find(on: mac, trusted: true)
        guard case let .choose(links, _) = desktop.phase, let link = links.first else {
            Issue.record("Expected links, found \(desktop.phase)")
            return
        }
        let look = try #require(desktop.request?.look)
        let app = try #require(front.front)
        desktop.request?.link = await mac.accessibilityReader.link(link, in: look, while: { true })
        try #require(desktop.request?.link != nil)
        let site = try #require(DesktopSite.resolve("Visit https://example.org/remove?item=1 in Safari", from: app))
        desktop.phase = .site(site)
        await desktop.proceed(on: mac)
        #expect(desktop.phase == .site(site) && desktop.awaitsApproval)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A menu command runs with no click only with a known name [control:desktop-approval-menu]", arguments: [
        ("Show Sidebar", true), ("Move to Trash", false), ("New Note", false)
    ])
    func menuSteps(name: String, isFree: Bool) async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem(name)])])
        let mac = try makeFreeMac(menus: menus)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Menu \(name)"
        await desktop.find(on: mac, trusted: true)
        #expect(menus.pressed == (isFree ? [name] : []), "\(desktop.phase)")
        #expect(desktop.awaitsApproval != isFree)
    }

    @Test("App switches and window moves run with no click, and “put it back” too [control:desktop-approval-windows]")
    func freeArrangement() async throws {
        let fixture = ScreenFixture()
        let (mac, apps) = try pairOfApps(fixture, change: .none)
        mac.ask.services.preferences.approval = .destructive
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Open Notes and Calendar side by side on display 2"
        await ask.find(on: mac, trusted: true)
        #expect(ask.remaining.isEmpty && front.front?.processID == apps[1].processID, "\(ask.phase)")
        #expect(fixture.port.frame(71) == CGRect(x: -1200, y: 30, width: 600, height: 840))
        #expect(fixture.port.frame(72) == CGRect(x: -600, y: 30, width: 600, height: 840))
        ask.reset()
        await ask.take(utterance: "put it back", on: mac)
        #expect(fixture.port.frame(72) == fixture.original, "\(ask.phase)")
        #expect(fixture.port.frame(71) == CGRect(x: -1200, y: 30, width: 600, height: 840))
    }

    @Test("A calculation asks before All Clear and then runs its keys [control:desktop-approval-calculator]")
    func calculation() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Calculation", [
            .button("All Clear").placed(x: 20, y: 40), .button("2").placed(x: 20, y: 10),
            .button("Plus").placed(x: 110, y: 10), .button("Equals").placed(x: 200, y: 10)
        ])])
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.calculator"), name: "Calculator"),
            opensWebPages: false
        )
        desktop.words = "add 2 and 2"
        await desktop.find(on: mac, trusted: true)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty, "\(desktop.phase)")
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["All Clear", "2", "Plus", "2", "Equals"], "\(desktop.phase)")
        #expect(desktop.phase == .ended(.done) && desktop.remaining.isEmpty)
    }

    @Test(
        "An address that carries words waits, and a plain address does not [control:desktop-approval-site]",
        arguments: [
            ("Visit https://example.org/docs in Safari", true), ("Visit https://example.org/?q=tea in Safari", false),
            ("Search for “tea” on Wikipedia in Safari", false), ("Search the web for tea in Safari", false)
        ]
    )
    func addresses(request: String, isKnown: Bool) async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let app = try #require(front.front)
        let words = try DesktopPlan.make(request).steps.first?.value ?? request
        guard let site = DesktopSite.resolve(words, from: app) else {
            #expect(!isKnown, "No address in \(words)")
            return
        }
        desktop.talk.isTrusted = false
        desktop.words = "Preview"
        await desktop.find(on: mac)
        desktop.phase = .site(site)
        #expect(desktop.isKnownStep == isKnown, "\(words)")
    }

    @Test("A radio button waits, and a tab does not [control:desktop-approval-radio]", arguments: [
        ("Blue", nil, false), ("Blue", "AXTabButton", true), ("Close", "AXTabButton", false), ("Next Page", nil, true)
    ])
    func radioButtons(name: String, subrole: String?, isFree: Bool) async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        var part = FakePart(role: "AXRadioButton", title: name).placed(x: 100, y: 100)
        part.subrole = subrole
        windows.show([.window("Letter", [part])])
        desktop.words = "Click \(name)"
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed == (isFree ? [name] : []), "\(desktop.phase)")
        #expect(desktop.awaitsApproval != isFree)
    }

    @Test("A view of the Calendar runs with no click [control:desktop-approval-calendar]", arguments: ["Week", "Never"])
    func calendarView(name: String) async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Calendar", [FakePart(role: "AXRadioButton", title: name).placed(x: 100, y: 100)])])
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.iCal"), name: "Calendar"),
            opensWebPages: false
        )
        desktop.words = "Click \(name)"
        await desktop.find(on: mac, trusted: true)
        #expect(windows.pressed == (name == "Week" ? [name] : []), "\(desktop.phase)")
    }

    @Test("A row holds while words wait for their turn [control:desktop-approval-hold]")
    func holdsForWords() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.phase = .acting
        let waiting = Task { await desktop.take(utterance: "Open the archive", on: mac) }
        try await waitUntil { desktop.isHearing }
        desktop.phase = .idle
        await waiting.value
        #expect(!desktop.isHearing)
    }

    @Test("Words that waited for a step do nothing after a stop [control:desktop-approval-queue]")
    func queuedWords() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.phase = .acting
        let waiting = Task { await desktop.take(utterance: "Click Preview", on: mac) }
        try await waitUntil { desktop.isHearing }
        desktop.cancel()
        desktop.phase = .ended(.stopped)
        await waiting.value
        #expect(windows.pressed.isEmpty && desktop.phase == .ended(.stopped))
    }

    @Test("Vetro hears “stop” while a row of steps runs [control:desktop-approval-stop]")
    func stopDuringRow() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.waits.app = DesktopWaits().app
        turnsPages()
        mac.ask.services.preferences.approval = .every
        await desktop.take(utterance: Array(repeating: "Next Page", count: 8).joined(separator: " then "), on: mac)
        try #require(desktop.awaitsApproval && desktop.remaining.count == 7)
        mac.ask.services.preferences.approval = .destructive
        desktop.finish(.done)
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { windows.pressed.count == 1 && desktop.talk.ear.phase == .listening }
        try #require(backend.latestSession).emit(.volatile("Stop"))
        try await waitUntil { desktop.remaining.isEmpty && !desktop.isBusy }
        #expect(windows.pressed.count < 5, "\(windows.pressed.count) steps ran")
    }

    @Test(
        "A row waits while the person speaks, and goes on after words that mean nothing",
        arguments: ["um", "the radio"]
    )
    func rowWaits(noise: String) async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.waits.app = DesktopWaits().app
        turnsPages()
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        let row = Task {
            await desktop.take(utterance: "Next Page then Next Page then Next Page then Next Page", on: mac)
        }
        try await waitUntil { windows.pressed.count == 1 }
        let session = try #require(backend.latestSession)
        session.emit(.volatile("no wait the"))
        await row.value
        let held = windows.pressed.count
        try await Task.sleep(for: .milliseconds(60))
        #expect(held < 4 && windows.pressed.count == held)
        session.emit(.finalized(noise))
        try await skipPause(after: noise == "um" ? "" : noise, in: desktop)
        try await waitUntil { windows.pressed.count == 4 }
    }

    @Test("Stop, Show Only and the limits of an app also hold with no approval [control:desktop-approval-limits]")
    func freeLimits() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        turnsPages()
        windows.state.withLock { state in
            state.afterPress = { Task { @MainActor in desktop.cancel() } }
        }
        await desktop.take(utterance: "Next Page then Next Page then Next Page", on: mac)
        #expect(windows.pressed == ["Next Page"] && desktop.remaining.isEmpty)
        #expect(desktop.phase == .ended(.stopped))
        desktop.reset()
        mac.ask.services.preferences.guided["com.example.letter"] = "Letter"
        await desktop.take(utterance: "Next Page", on: mac)
        mac.ask.services.preferences.guided = [:]
        mac.ask.services.preferences.blocked["com.example.letter"] = "Letter"
        await desktop.take(utterance: "Next Page", on: mac)
        #expect(windows.pressed == ["Next Page"])
    }

    @Test("A plan of a model waits, and a plan of the rules starts [control:desktop-approval-plan]", arguments: [
        ("my notes belong over there at the right, I think", true), ("I want my notes on the right", false)
    ])
    func planWaits(request: String, isGuess: Bool) async throws {
        let model = FixedPlanner(answer: ["Put Notes on the right half"])
        let mac = try makeFreeMac(model: model, applications: withNotes)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: request, on: mac)
        if isGuess {
            guard case .suggestion = desktop.phase else {
                Issue.record("Expected a plan, found \(desktop.phase)")
                return
            }
            await desktop.prepareSuggestion(on: mac, edit: false)
        }
        #expect(desktop.phase == .ended(.changed), "The app switch did not start, \(desktop.phase)")
        #expect(windows.pressed.isEmpty)
    }
}
