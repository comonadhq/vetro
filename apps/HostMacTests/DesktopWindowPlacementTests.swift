import AppKit
import CoreProtocol
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private func otherDocuments() {
        windows.show([
            .window("Notes").placed(x: 100, y: 150),
            .window("Summer", [.button("Preview").placed(x: 120, y: 180)]).placed(x: 260, y: 100),
            .window("Winter").placed(x: 480, y: 320)
        ])
        windows.state.withLock { state in
            for item in state.windows {
                state.frames[item]?.size = CGSize(width: 640, height: 420)
            }
        }
    }

    @Test("Choosing a window keeps the next step, needs approval and verifies the new focus")
    func windowChooser() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        otherDocuments()
        windows.state.withLock { $0.focusOnRaise = true }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = try #require(DesktopPlan.prepending(DesktopPlan.chooseWindow, to: "Preview"))
        await desktop.find(on: mac)
        guard case let .windows(items) = desktop.phase else {
            Issue.record("No window choices \(desktop.phase)")
            return
        }
        #expect(items.map(\.title) == ["Summer", "Winter"])
        try requestImage(mac, name: "windows", height: 368, expected: ["Summer", "Winter", "Stop"])
        let selected = try #require(items.first)
        await desktop.focusWindow(selected, on: mac)
        desktop.reviewWindow(selected, on: mac)
        #expect(desktop.phase == .focus(selected))
        #expect(windows.state.withLock { $0.broughtToFront.isEmpty })
        try requestImage(mac, name: "focus", height: 337, expected: ["Summer", "Preview", "Bring Window to Front"])
        await desktop.focusWindow(selected, on: mac)
        #expect(desktop.phase == .ended(.done) && desktop.feedback == .focused)
        await desktop.focusWindow(selected, on: mac)
        #expect(windows.state.withLock { $0.broughtToFront } == ["Summer"])
        await desktop.next(on: mac)
        guard case let .review(item, _, _) = desktop.phase else {
            Issue.record("No fresh review in the new window \(desktop.phase)")
            return
        }
        #expect(item.name == "Preview" && desktop.request?.look?.windowTitle == "Summer")
        #expect(windows.pressed.isEmpty)
    }

    @Test("Continuing a window switch requires the chosen document to stay in front", arguments: [false, true])
    func changedDocumentBeforeNext(rename: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        otherDocuments()
        windows.state.withLock { $0.focusOnRaise = true }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Switch to window “Summer” then Preview"
        await desktop.find(on: mac)
        guard case let .focus(selection) = desktop.phase else {
            Issue.record("No review of the named window")
            return
        }
        await desktop.focusWindow(selection, on: mac)
        try #require(desktop.phase == .ended(.done) && desktop.remaining.count == 1)
        windows.state.withLock { state in
            if rename {
                state.parts[state.windows[1]]?.title = "Winter"
            } else {
                state.focused = nil
            }
        }
        await desktop.next(on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(desktop.remaining.isEmpty && desktop.request == nil && windows.pressed.isEmpty)
    }

    @Test("Two documents with indistinguishable names and frames are omitted")
    func ambiguousDocuments() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        otherDocuments()
        windows.state.withLock { state in
            state.parts[state.windows[2]]?.title = "Summer"
            state.frames[state.windows[2]] = state.frames[state.windows[1]]
        }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = DesktopPlan.chooseWindow
        await desktop.find(on: mac)
        #expect(desktop.phase == .windows([]))
    }

    enum FocusChange: CaseIterable { case lock, replace, rename, sheet, pause, noEffect }

    @Test("A stale window cannot use a review and an unchanged focus ends the plan", arguments: FocusChange.allCases)
    func targetWindowChanged(_ change: FocusChange) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        otherDocuments()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Switch to window “Summer” then Preview"
        await desktop.find(on: mac)
        guard case let .focus(selection) = desktop.phase else {
            Issue.record("No review of the named window \(desktop.phase)")
            return
        }
        switch change {
        case .lock: power.setScreenLocked(true)
        case .replace: otherDocuments()
        case .rename, .sheet:
            windows.state.withLock { state in
                let target = state.windows[1]
                if change == .rename { state.parts[target]?.title = "Another document" }
                if change == .sheet { state.parts[target]?.isModal = true }
            }
        case .pause: desktop.pause(on: mac)
        case .noEffect: break
        }
        await desktop.focusWindow(selection, on: mac)
        if change == .noEffect {
            #expect(desktop.phase == .ended(.unconfirmed) && desktop.remaining.isEmpty)
            #expect(windows.state.withLock { $0.broughtToFront } == ["Summer"])
        } else {
            #expect(windows.state.withLock { $0.broughtToFront.isEmpty })
        }
        #expect(windows.pressed.isEmpty)
    }

    private struct ScreenFixture {
        let original = CGRect(x: 210, y: 120, width: 600, height: 450)
        let port: FakeWindows
        let areas: FakeDisplayAreas

        @MainActor
        init(id: UInt32 = 1, title: String = "Summer") {
            port = FakeWindows([.init(id: id, processID: FakeJobWindows.processID, title: title, frame: original)])
            areas = FakeDisplayAreas([0, -1200].enumerated().map { index, left in
                DisplayArea(
                    displayID: UInt32(index + 1),
                    uuid: UUID(),
                    frame: CGRect(x: left, y: 0, width: 1200, height: 900),
                    visible: CGRect(x: left, y: 30, width: 1200, height: 840)
                )
            })
        }
    }

    private func startMove(_ fixture: ScreenFixture, request: String) async throws -> HostSessionController {
        let mac = try makeMac(windowServices: HostWindowServices(port: fixture.port, displays: fixture.areas))
        let window = try #require(fixture.port.windows(of: FakeJobWindows.processID).first)
        windows.state.withLock { $0.focused = window.element }
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = request
        await desktop.find(on: mac)
        return mac
    }

    @Test("Two named apps can share a numbered display without interpreting the names as actions")
    func layoutGrammar() throws {
        let request = "Open Notes and Calendar side by side on display 2"
        #expect(try DesktopPlan.make(request).steps.map(\.value) == [
            "Launch “Notes”", "Tile window left on display 2",
            "Launch “Calendar”", "Tile window right on display 2"
        ])
        let running = try DesktopPlan.make("Tile TextEdit and Preview side by side.")
        #expect(running.steps.map(\.value) == [
            "Switch to “TextEdit”", "Tile window left on display 1",
            "Switch to “Preview”", "Tile window right on display 1"
        ])
        let literal = "Type “\(request)” into Search"
        #expect(try DesktopPlan.make(literal).steps.map(\.value) == [literal])
        for input in [
            "Open Notes and notes side by side", "Open Notes and Calendar side by side on display 0",
            "Open Notes and Calendar and Mail side by side", "Tile Notes and Preview side by side on screen -1"
        ] {
            #expect(throws: AskPlan.Problem.self) { try DesktopPlan.make(input) }
        }
        #expect(GoalSteps.accepts("Fill the window and read the visible text"))
        #expect(!GoalSteps.accepts("Fill the window and fill Subject with Monday"))
    }

    enum TileChange: CaseIterable {
        case none, plan, missing, blocked, removed, changed, restore, paused, edit, revoked, launching, stopped
    }

    private func pairOfApps(
        _ fixture: ScreenFixture, change: TileChange
    ) throws -> (HostSessionController, [OpenAppProcess]) {
        let port = fixture.port
        let first = try FrontApp(
            processID: 71,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.notes"), name: "Notes"),
            opensWebPages: false
        )
        let second = try FrontApp(
            processID: 72,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.calendar"), name: "Calendar"),
            opensWebPages: false
        )
        let apps = [first, second].map { app in
            OpenAppProcess(
                processID: app.processID,
                launchDate: Date(),
                name: app.app.name,
                bundleID: app.app.bundleID.value,
                bundlePath: "/System/Applications/\(app.app.name).app"
            )
        }
        let applications = DesktopApplications(
            running: { change == .missing ? [apps[0]] : apps },
            activate: { [front, windows] _, choice in
                let app = choice == apps[0] ? first : second
                Task { @MainActor in
                    front.front = app
                    port.bringToFront(UInt32(app.processID))
                    let element = try? port.windows(of: app.processID).first?.element
                    windows.state.withLock { $0.focused = element }
                }
                return true
            },
            isFrontmost: { _ in true }
        )
        for app in [first, second] {
            port.add(.init(
                id: UInt32(app.processID), processID: app.processID, title: app.app.name, frame: fixture.original
            ))
        }
        let services = HostWindowServices(port: port, displays: fixture.areas)
        let mac = try makeMac(windowServices: services, applications: applications)
        mac.turnAsk(true)
        return (mac, apps)
    }

    @Test("Two apps share one display with a review for each step", arguments: TileChange.allCases)
    func arrangeApps(_ change: TileChange) async throws {
        let fixture = ScreenFixture()
        let port = fixture.port
        let (mac, apps) = try pairOfApps(fixture, change: change)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        if change == .blocked { mac.ask.services.preferences.blocked["com.example.calendar"] = "Calendar" }
        if change == .removed { fixture.areas.list.removeLast() }
        if change == .plan {
            mac.ask.services.assistant.select(.builtIn)
            ask.mode = .plan
        }
        ask.words = "Open Notes and Calendar side by side on display 2"
        await ask.find(on: mac)
        if [.missing, .blocked, .removed].contains(change) {
            #expect(!ask.isBusy && ask.remaining.isEmpty && front.front?.app.name == "Letter")
            #expect(port.effects.isEmpty)
            return
        }
        guard case .suggestion = ask.phase else {
            Issue.record("No layout plan \(ask.phase)")
            return
        }
        if change == .none {
            try requestImage(mac, name: "layout", height: 440, expected: [
                "Notes", "Calendar", "Display 2", "Review First Step", "Stop"
            ])
        }
        if change == .edit {
            await ask.prepareSuggestion(on: mac, edit: true)
            #expect(ask.phase == .idle && ask.words.hasPrefix("Launch “Notes”") && ask.layout == nil)
            return
        }
        if change == .paused {
            ask.pause(on: mac)
            await ask.resume(on: mac)
        }
        if change == .revoked { mac.ask.services.preferences.guided["com.example.notes"] = "Notes" }
        await ask.acceptSuggestion(on: mac)
        if change == .revoked {
            #expect(ask.phase == .ended(.changed) && ask.layout == nil && port.effects.isEmpty)
            return
        }
        try await reviewBothApps(fixture, on: mac, apps: apps, change: change)
    }

    private func reviewBothApps(
        _ fixture: ScreenFixture, on mac: HostSessionController, apps: [OpenAppProcess], change: TileChange
    ) async throws {
        let ask = mac.ask.services.desktop
        let port = fixture.port
        try #require(ask.phase == .bringForward(.running(apps[0])) && port.effects.isEmpty)
        for index in [0, 1] {
            try #require(ask.phase == .bringForward(.running(apps[index])))
            await ask.approveAppChange(on: mac)
            if index == 0, change == .launching || change == .stopped {
                let id = UInt32(apps[index].processID)
                port.change(id) { $0.failure = .noAnswer }
                Task {
                    try? await Task.sleep(for: .milliseconds(130))
                    if change == .stopped { ask.cancel() }
                    port.change(id) { $0.failure = nil }
                }
            }
            await ask.next(on: mac)
            if change == .stopped {
                #expect(ask.phase == .ended(.stopped) && port.effects.isEmpty && ask.remaining.isEmpty)
                return
            }
            guard case let .window(move, false) = ask.phase else {
                Issue.record("Missing tile review \(ask.phase)")
                return
            }
            let id = UInt32(apps[index].processID)
            #expect(move.proposed == CGRect(x: index == 0 ? -1200 : -600, y: 30, width: 600, height: 840))
            #expect(port.frame(id) == fixture.original)
            await ask.placeWindow(move, restore: false, on: mac)
            try #require(port.frame(id) == move.proposed)
            if change == .restore {
                await ask.placeWindow(move, restore: true, on: mac)
                #expect(port.frame(id) == fixture.original && ask.remaining.isEmpty)
                #expect(front.front?.processID == apps[0].processID)
                return
            }
            if index == 0 {
                await ask.next(on: mac)
                if change == .changed {
                    fixture.areas.list.removeLast()
                    await ask.approveAppChange(on: mac)
                    #expect(ask.phase == .ended(.changed) && front.front?.processID == apps[0].processID)
                    return
                }
            }
        }
        #expect(ask.remaining.isEmpty && front.front?.processID == apps[1].processID && windows.pressed.isEmpty)
    }

    @Test("Review a half-screen placement, verify it once and restore the same window")
    func tileAndRestore() async throws {
        let fixture = ScreenFixture()
        let mac = try await startMove(fixture, request: "Put this window on the left half")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("No window preview, got \(desktop.phase)")
            return
        }
        #expect(fixture.port.effects.isEmpty)
        #expect(move.proposed == CGRect(x: 0, y: 30, width: 600, height: 840))
        try checkPlacement(mac, name: "placement", expecting: ["Summer", "Move Window", "Stop"])
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(fixture.port.frame(1) == move.proposed)
        #expect(desktop.phase == .window(move, restore: true))
        let applied = fixture.port.effects
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(fixture.port.effects == applied)
        try checkPlacement(mac, name: "placed", expecting: ["Window moved", "Restore", "Done"])
        await desktop.placeWindow(move, restore: true, on: mac)
        #expect(fixture.port.frame(1) == fixture.original)
        #expect(desktop.phase == .restoredWindow)
    }

    private func checkPlacement(_ mac: HostSessionController, name: String, expecting: [String]) throws {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = DesktopBar.Layout.card.frame(in: area, near: nil, height: 456).size
        let panel = DesktopAskView(mac: mac, desktop: mac.ask.services.desktop)
            .frame(width: size.width, height: size.height)
        let text = try visibleText(of: panel, expecting: expecting)
        #expect(text.showsAll, "\(text)")
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let url = URL(filePath: folder, directoryHint: .isDirectory).appending(path: "mac-\(name)-light.png")
        try hostPNG(of: panel, in: .aqua).write(to: url)
    }

    enum WindowChange: CaseIterable { case moved, renamed, screenRemoved, locked, newFocus, fullScreen, stopped }

    @Test("Review is tied to this window and display configuration", arguments: WindowChange.allCases)
    func staleMove(_ change: WindowChange) async throws {
        let fixture = ScreenFixture()
        let mac = try await startMove(fixture, request: "Move this window to display 2")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("Expected a move to the second display, got \(desktop.phase)")
            return
        }
        #expect(move.proposed.minX < 0)
        switch change {
        case .moved: fixture.port.change(1) { $0.frame.origin.x += 20 }
        case .renamed: fixture.port.change(1) { $0.title = "Winter" }
        case .screenRemoved: fixture.areas.list.removeLast()
        case .locked: power.setScreenLocked(true)
        case .newFocus: windows.state.withLock { $0.focused = nil }
        case .fullScreen: fixture.port.change(1) { $0.isFullScreen = true }
        case .stopped: desktop.cancel()
        }
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(fixture.port.effects.isEmpty)
        #expect(!desktop.isBusy)
    }

    @Test("Restore leaves an owner's subsequent move in place")
    func ownerMove() async throws {
        let fixture = ScreenFixture()
        let mac = try await startMove(fixture, request: "Centre the window")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("No center preview")
            return
        }
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(fixture.port.effects == [.position(1, CGPoint(x: 300, y: 225))])
        fixture.port.change(1) { $0.frame.origin.x += 10 }
        await desktop.placeWindow(move, restore: true, on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(fixture.port.frame(1)?.origin.x == 310)
        #expect(fixture.port.effects.count == 1)
    }

    @Test("Continuing a move rereads the same window and asks before pressing its button")
    func continueAfterMove() async throws {
        let fixture = ScreenFixture(id: 4, title: "Letter")
        let mac = try await startMove(fixture, request: "Tile this window left then click Preview")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try #require(windows.state.withLock { $0.focused == $0.windows.first })
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("Missing placement before a second step, got \(desktop.phase)")
            return
        }
        await desktop.next(on: mac)
        #expect(fixture.port.effects.isEmpty && desktop.number == 1)
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(desktop.phase == .window(move, restore: true))
        try checkPlacement(mac, name: "continue", expecting: ["Window moved", "Restore", "Continue", "Preview"])
        let applied = fixture.port.effects
        await desktop.next(on: mac)
        guard case let .review(button, .press, .exactName) = desktop.phase else {
            Issue.record("Expected a fresh review, got \(desktop.phase)")
            return
        }
        #expect(button.name == "Preview" && desktop.number == 2 && desktop.remaining.isEmpty)
        await desktop.placeWindow(move, restore: true, on: mac)
        #expect(fixture.port.effects == applied && windows.pressed.isEmpty)
    }

    enum AfterMove: CaseIterable { case renamed, moved, displayRemoved, newFocus, locked, restored, stopped }

    @Test("An already centered window needs no action and has no restore")
    func alreadyPositioned() async throws {
        let fixture = ScreenFixture()
        fixture.port.change(1) { $0.frame.origin = CGPoint(x: 300, y: 225) }
        let mac = try await startMove(fixture, request: "Center this window then read this window")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        guard case let .window(move, true) = desktop.phase else {
            Issue.record("No option to continue")
            return
        }
        #expect(move.alreadyInPlace)
        await desktop.placeWindow(move, restore: true, on: mac)
        await desktop.next(on: mac)
        #expect(desktop.phase == .readConsent && desktop.number == 2 && fixture.port.effects.isEmpty)
    }

    @Test("A changed or restored placement ends the pending plan", arguments: AfterMove.allCases)
    func stopAfterMove(_ change: AfterMove) async throws {
        let fixture = ScreenFixture()
        let mac = try await startMove(fixture, request: "Center this window then read this window")
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("No move to review")
            return
        }
        await desktop.placeWindow(move, restore: false, on: mac)
        try #require(desktop.phase == .window(move, restore: true))
        switch change {
        case .renamed: fixture.port.change(1) { $0.title = "Winter" }
        case .moved: fixture.port.change(1) { $0.frame.origin.x += 2 }
        case .displayRemoved: fixture.areas.list.removeLast()
        case .newFocus: windows.state.withLock { $0.focused = nil }
        case .locked: power.setScreenLocked(true)
        case .restored: await desktop.placeWindow(move, restore: true, on: mac)
        case .stopped: desktop.cancel()
        }
        await desktop.next(on: mac)
        #expect(desktop.remaining.isEmpty && desktop.request == nil && desktop.number == 1)
        #expect(windows.pressed.isEmpty && desktop.phase != .readConsent)
        if change == .restored { #expect(desktop.phase == .restoredWindow) }
    }
}
