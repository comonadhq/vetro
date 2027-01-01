import AccessibilityReader
import AppKit
import CoreProtocol
import Testing
@testable import VetroHost

extension DesktopAskTests {
    @Test("An installed app opens only after a review, then a fresh request uses the confirmed app")
    func launchInstalled() async throws {
        let candidate = try #require(InstalledMacApp.lookup("Calculator").first)
        #expect(candidate.verified())
        #expect(candidate.url.path == "/System/Applications/Calculator.app")
        #expect(InstalledMacApp.lookup("../Calculator").isEmpty)
        let running = OpenAppProcess(
            processID: 5141,
            launchDate: Date(),
            name: candidate.name,
            bundleID: candidate.bundleID,
            bundlePath: candidate.url.path
        )
        let target = try FrontApp(
            processID: running.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID(candidate.bundleID), name: candidate.name),
            opensWebPages: false
        )
        let list = RunningList()
        let apps = DesktopApplications(
            running: { list.apps },
            activate: { _, _ in false },
            isFrontmost: { _ in true },
            opening: AppOpening(
                lookup: { $0 == candidate.name ? [candidate] : [] },
                unchanged: { $0 == candidate },
                open: { [front] application, complete in
                    #expect(application == candidate)
                    Task { @MainActor in
                        list.apps.append(running)
                        front.front = target
                        complete(running.processID)
                    }
                }
            )
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Open Calculator then New Window"
        await desktop.find(on: mac)
        #expect(desktop.phase == .bringForward(.installed(candidate)))
        #expect(list.apps.isEmpty)
        await desktop.approveAppChange(on: mac)
        #expect(list.apps == [running])
        #expect(desktop.appName == candidate.name)
        #expect(desktop.remaining.first?.value == "New Window")
        await desktop.approveAppChange(on: mac)
        #expect(list.apps.count == 1)
    }

    @Test("A changed installation cannot consume the earlier approval")
    func replacedInstallation() async throws {
        let candidate = try #require(InstalledMacApp.lookup("Calculator").first)
        let apps = DesktopApplications(
            running: { [] },
            activate: { _, _ in false },
            isFrontmost: { _ in true },
            opening: AppOpening(
                lookup: { _ in [candidate] },
                unchanged: { _ in false },
                open: { _, _ in Issue.record("Launched a changed app") }
            )
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Launch Calculator"
        await desktop.find(on: mac)
        #expect(desktop.phase == .bringForward(.installed(candidate)))
        await desktop.approveAppChange(on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(front.front?.app.name == "Letter")
    }

    @Test("Switching apps requires consent and a matching foreground process before the next request")
    func approvedApp() async throws {
        let target = try FrontApp(
            processID: 5123,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.photos"), name: "Photos"),
            opensWebPages: false
        )
        let app = OpenAppProcess(
            processID: target.processID,
            launchDate: Date(),
            name: "Photos",
            bundleID: target.app.bundleID.value,
            bundlePath: "/Applications/Photos.app"
        )
        let apps = DesktopApplications(
            running: { [app] },
            activate: { [front] _, choice in
                guard choice == app else { return false }
                Task { @MainActor in front.front = target }
                return true
            },
            isFrontmost: { _ in true }
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Switch to Photos then Preview"
        await desktop.find(on: mac)
        #expect(desktop.phase == .bringForward(.running(app)))
        #expect(front.front?.app.name == "Letter")
        await desktop.approveAppChange(on: mac)
        #expect(desktop.phase == .ended(.done))
        #expect(desktop.appName == "Photos")
        #expect(desktop.remaining.first?.value == "Preview")
        front.front = nil
        await desktop.next(on: mac)
        #expect(desktop.phase == .ended(.changed))
    }

    @Test("App switching rejects ambiguous, replaced and protected apps")
    func blockedApp() async throws {
        let app = OpenAppProcess(
            processID: 1125,
            launchDate: Date(),
            name: "Notes",
            bundleID: "com.example.notes",
            bundlePath: "/Applications/Notes.app"
        )
        let terminal = OpenAppProcess(
            processID: 1126,
            launchDate: Date(),
            name: "Terminal",
            bundleID: "com.apple.Terminal",
            bundlePath: "/Applications/Terminal.app"
        )
        let launched = RunningList()
        launched.apps = [app, app, terminal]
        let apps = DesktopApplications(
            running: { launched.apps },
            activate: { _, _ in
                Issue.record("Unexpected app switch")
                return false
            },
            isFrontmost: { _ in true }
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let current = try #require(front.front)
        #expect(apps.otherApps(from: current).isEmpty)
        #expect(apps.resolve("Open Terminal", from: current) == .unavailable)
        #expect(apps.resolve("Switch to Notes", from: current) == .unavailable)
        #expect(apps.resolve("Do not open Notes", from: current) == .unrelated)
        launched.apps = [app]
        #expect(apps.otherApps(from: current) == [app])
        let draft = try #require(apps.suggestedDraft(for: app, from: current, keeping: "Where is Search?"))
        #expect(try AskPlan(draft).steps.map(\.value) == ["Switch to \"Notes\"", "Where is Search?"])
        let full = Array(repeating: "Preview", count: AskPlan.maximum).joined(separator: " then ")
        #expect(apps.suggestedDraft(for: app, from: current, keeping: full) == nil)
        #expect(apps.suggestedDraft(for: app, from: current, keeping: "a then b then c then d then e") != nil)
        #expect(apps.suggestedDraft(for: app, from: current, keeping: "Open Calendar, actually open Mail") == nil)
        let expanded = Array(repeating: "Find “x”", count: 10).joined(separator: "; ")
        #expect(apps.suggestedDraft(for: app, from: current, keeping: expanded) == nil)
        desktop.words = "Open Notes"
        await desktop.find(on: mac)
        #expect(desktop.phase == .bringForward(.running(app)))
        launched.apps = []
        #expect(apps.suggestedDraft(for: app, from: current, keeping: "Preview") == nil)
        await desktop.approveAppChange(on: mac)
        #expect(desktop.phase == .ended(.changed))
    }

    @Test("Direct window questions start a read-only lookup without changing modes")
    func directQuestion() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Where is Preview?"
        await desktop.find(on: mac)
        let overview = try #require(desktop.overview)
        #expect(overview.counts[.button] == 2)
        #expect(desktop.mode == .review)
        await desktop.approve(on: mac)
        #expect(desktop.overview != nil)
    }

    @Test("The bar opens upward, keeps its anchor and stays within each display")
    func barGeometry() {
        let area = CGRect(x: -1360, y: 81, width: 1360, height: 805)
        let entry = DesktopBar.Layout.entry.frame(in: area, near: nil)
        let anchor = CGPoint(x: entry.midX, y: entry.minY)
        for layout in [DesktopBar.Layout.card, .folded, .entry] {
            let frame = layout.frame(in: area, near: anchor)
            #expect(frame.minY == entry.minY)
            #expect(frame.midX == entry.midX)
            #expect(area.contains(frame))
            let edge = layout.frame(in: area, near: CGPoint(x: area.minX, y: area.maxY))
            #expect(area.contains(edge))
        }
        let small = CGRect(x: 400, y: 0, width: 420, height: 380)
        #expect(small.contains(DesktopBar.Layout.card.frame(in: small, near: nil)))
    }
}

@MainActor
private final class RunningList {
    var apps: [OpenAppProcess] = []
}

extension DesktopAskTests {
    @Test("The optional shortcut can stop a request and is released during a session")
    func shortcutLifecycle() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let key = FakeKey()
        let shortcut = DesktopShortcut(defaults: nil, register: key.install)
        shortcut.update(on: mac)
        #expect(shortcut.selection == .off && key.changes.isEmpty)
        shortcut.select(.letter, on: mac)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.isBusy)
        key.pressed?()
        #expect(desktop.phase == .ended(.stopped))
        key.pressed?()
        #expect(desktop.phase == .idle)
        #expect(desktop.words.isEmpty && !desktop.isBusy)
        mac.ask.services.panel.close()
        mac.activeSessionID = UUID()
        shortcut.update(on: mac)
        #expect(key.changes == [.letter, .off])
        mac.activeSessionID = nil
        shortcut.update(on: mac)
        #expect(key.changes == [.letter, .off, .letter])
        shortcut.select(.space, on: mac)
        #expect(shortcut.unavailable)
        #expect(key.pressed == nil)
    }
}

@MainActor
private final class FakeKey {
    var changes: [DesktopShortcut.Key] = []
    var pressed: (@MainActor () -> Void)?

    func install(_ key: DesktopShortcut.Key, at _: UInt16, action: @escaping @MainActor () -> Void) -> Bool {
        changes.append(key)
        pressed = key == .letter ? action : nil
        return key != .space
    }
}

extension DesktopAskTests {
    @Test("Ordinary navigation can find an exact menu item in an app without an open window")
    func menuPlan() async throws {
        let menus = FakeMenus([FakeItem("File", items: [
            FakeItem("New Window", action: "newWindow:"), FakeItem("New Window Group"),
            FakeItem("Save", action: "save:", key: "S")
        ])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "New Window then menu Save"
        await desktop.find(on: mac)
        guard case let .menuReview(first) = desktop.phase else {
            Issue.record("Expected a review of New Window, got \(desktop.phase)")
            return
        }
        #expect(first.command.title == "New Window" && menus.pressed.isEmpty)
        await desktop.approveMenu(on: mac)
        #expect(menus.pressed == ["New Window"])
        #expect(desktop.remaining.first?.value == "menu Save")
        await desktop.next(on: mac)
        guard case let .menuReview(second) = desktop.phase else {
            Issue.record("Expected a new review of Save")
            return
        }
        #expect(second.command.title == "Save")
        #expect(menus.pressed == ["New Window"])
        await desktop.approveMenu(on: mac)
        #expect(menus.pressed == ["New Window", "Save"])
    }

    @Test("A menu name that matches two paths needs a choice, and an ordinary miss cannot press a menu")
    func ambiguousMenu() async throws {
        let menus = FakeMenus([
            FakeItem("File", items: [FakeItem("New Window"), FakeItem("Delete")]),
            FakeItem("View", items: [FakeItem("New Window")])
        ])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "New Window"
        await desktop.find(on: mac)
        guard case let .menus(matches) = desktop.phase else {
            Issue.record("Expected two paths, got \(desktop.phase)")
            return
        }
        #expect(matches.rows.count == 2)
        await desktop.approveMenu(on: mac)
        desktop.reset()
        for text in ["Delete", "Do not use the menu Delete", "New Wind"] {
            desktop.words = text
            await desktop.find(on: mac)
            #expect(!desktop.isBusy)
            await desktop.approveMenu(on: mac)
            desktop.reset()
        }
        #expect(menus.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("An explicit browser stays in the website review even if another browser is in front")
    func explicitBrowser() async throws {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") != nil else { return }
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("org.mozilla.firefox"), name: "Firefox"),
            opensWebPages: true
        )
        desktop.words = "Open example.org/path in Safari then Review the results"
        await desktop.find(on: mac)
        guard case let .site(site) = desktop.phase else {
            Issue.record("Missing browser preview \(desktop.phase)")
            return
        }
        #expect(site.url.absoluteString == "https://example.org/path")
        #expect(site.bundle == "com.apple.Safari")
        try requestImage(mac, name: "browser", height: 410, expected: [
            "Open example.org", "In Safari", "Check all of it first", "Do It", "Stop"
        ])
        #expect(desktop.remaining.first?.value == "Review the results")
        let app = try #require(InstalledMacApp(url: URL(filePath: site.browser)))
        #expect(app.verified())
        mac.ask.services.preferences.blocked[site.bundle] = "Safari"
        await desktop.approveSite(on: mac)
        #expect(desktop.phase == .ended(.protectedApp))
    }

    @Test("The system browser can be discovered even when Applications holds a system alias")
    func systemBrowser() throws {
        guard FileManager.default.fileExists(atPath: "/Applications/Safari.app") else { return }
        let browser = try #require(InstalledMacApp.lookup("Safari").first)
        #expect(browser.bundleID == "com.apple.Safari")
        #expect(browser.verified())
    }

    @Test("Only a physical takeover pauses the current review and Resume reads the app again")
    func physicalTakeover() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        #expect(ask.takeoverHandler(on: mac) == nil)
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        let interrupted = try #require(ask.takeoverHandler(on: mac))
        interrupted(998)
        #expect(ask.canPause)
        interrupted(0)
        try #require(ask.isPaused && ask.request == nil && ask.remaining.count == 1)
        #expect(ask.takeoverHandler(on: mac) == nil)
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        await ask.resume(on: mac)
        interrupted(0)
        #expect(ask.canPause)
        let next = try #require(ask.takeoverHandler(on: mac))
        next(0)
        windows.show([.window("Notes", [.button("Replaced")])])
        await ask.resume(on: mac)
        #expect(ask.phase == .ended(.nothingFound))
        #expect(windows.pressed.isEmpty)
    }

    @Test("Typing in another app discards a pending text insertion without replaying the draft")
    func takeOverText() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Search then Preview"
        await ask.find(on: mac)
        ask.typed = "Draft"
        ask.reviewText(on: mac)
        let interrupted = try #require(ask.takeoverHandler(on: mac))
        interrupted(0)
        #expect(ask.phase == .ended(.changed))
        #expect(ask.typed.isEmpty && ask.words.isEmpty && ask.remaining.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("Marking the paused step complete leaves the next action for a new review")
    func manualPause() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        ask.pause(on: mac)
        ask.completedManually(on: mac)
        #expect(ask.feedback == .manual)
        #expect(ask.phase == .ended(.done))
        await ask.next(on: mac)
        guard case let .text(item, _) = ask.phase else {
            Issue.record("The next step should ask for text")
            return
        }
        #expect(item.name == "Search" && windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("A web search preserves quoted separators and a browser choice as one destination")
    func searchBrowserChoice() throws {
        let plan = try DesktopPlan.make("Search for “C++; in Chrome” on GitHub in Safari then Next Page")
        #expect(plan.steps.map(\.value) == [
            "Visit https://github.com/search?q=C%2B%2B%3B%20in%20Chrome in Safari", "Next Page"
        ])
        #expect(DesktopSite.selection("Open example.org with Edge")?.name == "Edge")
        #expect(DesktopSite.selection("Open example.org in Not a Browser") == nil)
        #expect(DesktopSite.selection("Search the web for “how to inspect a page in Safari”") == nil)
        #expect(DesktopSite.destination("Web search C++")?.query == "q=C%2B%2B")
    }

    @Test("An app change while paused cannot skip a step into another window")
    func manualPauseChanged() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        ask.pause(on: mac)
        front.front = nil
        ask.completedManually(on: mac)
        #expect(ask.phase == .ended(.changed))
        #expect(ask.remaining.isEmpty && windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("The typing key pauses a review and can release the keyboard without sending input")
    func typingShortcut() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let key = FakeKey()
        let other = FakeKey()
        let shortcut = DesktopShortcut(defaults: nil, register: key.install, registerTyping: other.install)
        shortcut.select(.letter, on: mac)
        #expect(other.changes == [.letter])
        #expect(shortcut.line(for: .conversation).contains("Add Option to pause a review and type"))
        let desktop = mac.ask.services.desktop
        defer { mac.ask.services.panel.close() }
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        let before = try #require(desktop.request)
        other.pressed?()
        try #require(desktop.isPaused && before.stop.isSet && desktop.replacement?.isEmpty == true)
        desktop.replacement = "Where is Preview?"
        other.pressed?()
        #expect(desktop.replacement == "Where is Preview?")
        #expect(desktop.words == "Preview" && desktop.remaining.first?.value == "Search")
        try requestImage(mac, name: "interrupt", height: 436, expected: ["Resume", "Review Instead", "Stop"])
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        await desktop.resume(on: mac)
        #expect(desktop.request !== before && desktop.replacement == nil && desktop.words == "Preview")
        #expect(desktop.remaining.first?.value == "Search")
        other.pressed?()
        desktop.replacement = "Where is Preview?"
        key.pressed?()
        #expect(desktop.phase == .ended(.stopped) && desktop.replacement == nil)
        let pending = other.pressed
        mac.activeSessionID = UUID()
        shortcut.update(on: mac)
        pending?()
        #expect(other.changes == [.letter, .off] && desktop.replacement == nil)
        #expect(windows.pressed.isEmpty)
    }
}
