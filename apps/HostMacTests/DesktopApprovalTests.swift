import AppKit
import AskEngine
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private func makeFreeMac(
        model: (any AskModel)? = nil, menus: FakeMenus? = nil, applications: DesktopApplications? = nil
    ) throws -> HostSessionController {
        let mac = try makeMac(model: model, menus: menus, applications: applications ?? .init(
            running: { [] }, activate: { _, _ in false }, isFrontmost: { _ in true }
        ))
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        return mac
    }

    private func turnsPages(withSearch: Bool = false) {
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
            await desktop.find(on: mac)
        }
        #expect(windows.pressed == ["Next Page", "Next Page"], "\(desktop.phase)")
        #expect(windows.state.withLock { $0.typed } == ["Search: tea"], "\(desktop.phase) \(desktop.remaining)")
        #expect(desktop.phase == .ended(.done) && desktop.remaining.isEmpty)
    }

    @Test("A click that another program sent starts no step without an approval [control:desktop-approval-hand]")
    func programClick() async throws {
        let mac = try makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.noteHand(DesktopHand(.program))
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty)
        desktop.reset()
        desktop.noteHand(DesktopHand(.hardware))
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(windows.pressed == ["Preview"])
        desktop.noteHand(DesktopHand(.program))
        await desktop.take(utterance: "Click Preview", on: mac)
        #expect(windows.pressed == ["Preview", "Preview"])
    }

    @Test("The Ask panel notes who sent each click [control:desktop-approval-panel]", arguments: [0, 4242])
    func panelNotesTheHand(sender: Int64) throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        let window = DesktopRequestPanel(
            contentRect: CGRect(x: 0, y: 0, width: 80, height: 40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.noteHand = { desktop.noteHand($0) }
        let click = try #require(CGEvent(
            mouseEventSource: nil,
            mouseType: .leftMouseDown,
            mouseCursorPosition: .zero,
            mouseButton: .left
        ))
        click.setIntegerValueField(.eventSourceUnixProcessID, value: sender)
        try window.sendEvent(#require(NSEvent(cgEvent: click)))
        #expect(desktop.talk.isFromProgram == (sender != 0))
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
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval, "\(desktop.phase)")
        await desktop.take(utterance: "yes", on: mac)
        #expect(desktop.talk.notice == .approveByHand && windows.pressed.isEmpty)
        desktop.reset()
        mac.ask.services.preferences.advanced = true
        for name in ["Archive", "Delete"] {
            desktop.words = name
            await desktop.find(on: mac)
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
        await desktop.find(on: mac)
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
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval && desktop.reviewedText == "tea", "\(desktop.phase)")
        desktop.reset()
        desktop.words = "Review the results"
        await desktop.find(on: mac)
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
        await desktop.find(on: mac)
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
        await ask.find(on: mac)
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
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty, "\(desktop.phase)")
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["All Clear", "2", "Plus", "2", "Equals"], "\(desktop.phase)")
        #expect(desktop.phase == .ended(.done) && desktop.remaining.isEmpty)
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

    @Test("A connected tool still needs a review for each step [control:desktop-approval-tool]")
    func toolStillAsks() async throws {
        let mac = try makeFreeMac()
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let look = Task { await link.handle(.look("Preview"), from: Data([3]), on: mac) }
        try await waitUntil { if case .share = desktop.phase { true } else { false } }
        await link.share(on: mac)
        let id = try await #require(UUID(uuidString: String(look.value.dropFirst().prefix(36))))
        let click = Task { await link.handle(.click(id), from: Data([3]), on: mac) }
        try await waitUntil { if case .review = desktop.phase { true } else { false } }
        await desktop.proceed(on: mac)
        #expect(desktop.awaitsApproval && windows.pressed.isEmpty)
        desktop.cancel()
        _ = await click.value
        #expect(windows.pressed.isEmpty)
    }
}

extension HostAskTests {
    @Test("A request from a phone still needs an approval for each step [control:desktop-approval-phone]")
    func phoneStillAsks() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.harness.controller.ask.services.preferences.approval = .destructive
        try await mac.ask("please press Preview")
        let request = try await mac.nextStep()
        #expect(mac.windows.pressed.isEmpty)
        try await mac.answer(request.approval, .denied)
        #expect(try await mac.nextEnd() == .denied)
        #expect(mac.windows.pressed.isEmpty)
    }
}
