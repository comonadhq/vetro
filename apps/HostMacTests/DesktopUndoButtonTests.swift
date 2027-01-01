import Commander
import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("The last finished row offers Undo", .serialized, .timeLimit(.minutes(1)))
struct DesktopUndoButtonTests {
    private let suite = DesktopAskTests()

    enum Kind: CaseIterable {
        case app, window, scroll, toggle, text

        var request: String {
            switch self {
            case .app: "Open Notes"
            case .window: "Tile this window left"
            case .scroll: "scroll down"
            case .toggle: "Turn on Grid"
            case .text: "Type tea in Search"
            }
        }
    }

    private func makeMac(for kind: Kind, _ fixture: DesktopAskTests.ScreenFixture) throws -> HostSessionController {
        let field = FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        suite.windows.show([FakePart(
            role: "AXWindow",
            title: "Letter",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [.box("Grid", 0).placed(x: 100, y: 100), .button("Preview").placed(x: 200, y: 100), field, bar]
        )])
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.edit("AXCheckBox") { $0.number = $0.number == 1 ? 0 : 1 }
            }
        }
        let windowServices = HostWindowServices(port: fixture.port, displays: fixture.areas)
        let notes = try FrontApp(
            processID: 71,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Notes"), name: "Notes"),
            opensWebPages: false
        )
        let running = suite.withNotes.running() + [OpenAppProcess(
            processID: FakeJobWindows.processID,
            launchDate: .distantPast,
            name: "Letter",
            bundleID: "com.example.letter",
            bundlePath: "/Applications/Letter.app"
        )]
        let mac = try suite.makeMac(windowServices: windowServices, applications: DesktopApplications(
            running: { running },
            activate: { [front = suite.front] _, _ in
                Task { @MainActor in front.front = notes }
                return true
            },
            isFrontmost: { _ in true }
        ))
        if kind == .window {
            let window = try #require(fixture.port.windows(of: FakeJobWindows.processID).first)
            suite.windows.state.withLock { $0.focused = window.element }
        }
        mac.turnAsk(true)
        return mac
    }

    @Test(
        "Each kind of step that Vetro can take back has the button [control:desktop-undo-button]",
        arguments: Kind.allCases
    )
    func eachKind(_ kind: Kind) async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: kind, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: kind.request, on: mac)
        #expect(desktop.awaitsApproval && desktop.talk.undoableTurn == nil, "\(desktop.phase)")
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undo.count == 1, "\(desktop.phase)")
        #expect(desktop.talk.undoableTurn == desktop.talk.conversation.turns.last?.id)
        #expect(desktop.talk.hasNews)
    }

    @Test("A later step with nothing to take back has no button for the earlier one [control:desktop-undo-row]")
    func laterStep() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undoableTurn != nil)
        desktop.reset()
        await desktop.take(utterance: "Click Preview", on: mac)
        await desktop.approveShown(on: mac)
        #expect(suite.windows.pressed == ["Grid", "Preview"])
        #expect(!desktop.talk.undo.isEmpty && desktop.talk.undoableTurn == nil)
    }

    enum SecondStep: CaseIterable {
        case refusedUndo, pausedStep
    }

    @Test(
        "An Undo that Vetro refuses moves no step back, and a pause counts no step [control:desktop-undo-count]",
        arguments: SecondStep.allCases
    )
    func countOfTheSteps(second: SecondStep) async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "scroll down then Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        await desktop.next(on: mac)
        if second == .pausedStep {
            desktop.pause(on: mac)
            await desktop.resume(on: mac)
        }
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undo.count == 2 && desktop.talk.undoableTurn != nil, "\(desktop.phase)")
        desktop.reset()
        switch second {
        case .refusedUndo:
            desktop.talk.discardUndoEntry()
            #expect(desktop.talk.undo.count == 1 && desktop.talk.undoableTurn == nil)
        case .pausedStep:
            await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
            await desktop.approveShown(on: mac)
            #expect(desktop.talk.undo.count == 1 && desktop.talk.undoableTurn != nil, "\(desktop.phase)")
        }
    }

    @Test("In one request, Undo belongs to the last step that ran [control:desktop-undo-step]", arguments: [
        ("Turn on Grid then Click Preview", 1, false), ("scroll down then Turn on Grid", 2, true)
    ])
    func stepsOfOneRequest(request: String, entries: Int, isOffered: Bool) async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: request, on: mac)
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undo.count == 1 && desktop.talk.undoableTurn == nil, "\(desktop.phase)")
        await desktop.next(on: mac)
        await desktop.approveShown(on: mac)
        let turns = desktop.talk.conversation.turns
        #expect(turns.count == 1 && turns.last?.result == .done, "\(desktop.phase)")
        #expect(desktop.talk.undo.count == entries)
        #expect((desktop.talk.undoableTurn != nil) == isOffered)
        guard isOffered else { return }
        desktop.reset()
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undo.count == 1 && desktop.talk.undoableTurn != nil, "\(desktop.phase)")
    }

    @Test("A click on Undo is the hand of the person, and it opens the way back [control:desktop-undo-hand]")
    func click() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        desktop.reset()
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.program))
        #expect(!desktop.awaitsApproval && desktop.talk.notice == .notByHand)
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(desktop.awaitsApproval && suite.windows.pressed == ["Grid"])
        await desktop.approveShown(on: mac)
        #expect(suite.windows.pressed == ["Grid", "Grid"] && desktop.talk.undoableTurn == nil)
    }

    @Test("A click on the microphone keeps a window that waits to go back [control:desktop-undo-waits]")
    func waitingWindow() async throws {
        let mac = try makeMac(for: .window, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let backend = FakeDictationBackend()
        let options = mac.ask.services.preferences
        (options.listening, options.speech.openInput) = (.tap, { _ in backend })
        let desktop = mac.ask.services.desktop
        defer {
            desktop.draft.clear()
            desktop.reset()
        }
        await desktop.take(utterance: "Tile this window left", on: mac)
        await desktop.approveShown(on: mac)
        #expect(desktop.takesNewRequest, "\(desktop.phase)")
        desktop.reset()
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        guard case .window(_, true) = desktop.phase else {
            Issue.record("No way back, found \(desktop.phase)")
            return
        }
        let card = desktop.phase
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.phase == card && desktop.isBusy && backend.totalStarts == 0)
        #expect(desktop.talk.notice == .afterStep)
    }

    @Test("A step of a connected tool gives no Undo to the row of another step [control:desktop-undo-tool]")
    func toolStep() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .scroll, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let (desktop, link) = (mac.ask.services.desktop, mac.ask.services.link)
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            desktop.reset()
            try? FileManager.default.removeItem(at: folder)
        }
        await desktop.take(utterance: "scroll down", on: mac)
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undoableTurn != nil, "\(desktop.phase)")
        desktop.reset()
        let app = try #require(suite.front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let look = Task { await link.handle(.look("Grid"), from: Data([1]), on: mac) }
        try await suite.waitUntil { if case .share = desktop.phase { true } else { false } }
        await link.share(on: mac)
        let answer = await look.value
        let id = try #require(UUID(uuidString: String(answer.dropFirst().prefix(36))))
        let click = Task { await link.handle(.click(id), from: Data([1]), on: mac) }
        try await suite.waitUntil { desktop.awaitsApproval }
        await desktop.approveShown(on: mac)
        _ = await click.value
        #expect(suite.windows.pressed == ["Grid"] && desktop.talk.undo.count == 2, "\(desktop.phase)")
        #expect(desktop.talk.undoableTurn == nil)
    }

    @Test("A spoken “undo that” that cannot work ends as Not done [control:desktop-undo-refused]")
    func refusedUndo() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        desktop.reset()
        suite.front.front = try FrontApp(
            processID: 71,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Notes"), name: "Notes"),
            opensWebPages: false
        )
        await desktop.take(utterance: "undo that", on: mac)
        #expect(desktop.noticeLine(on: mac)?.text == "The front app changed, so Vetro can’t undo that switch.")
        #expect(desktop.talk.conversation.turns.count == 2 && desktop.phase == .idle)
        #expect(desktop.talk.conversation.turns.last?.result == .missed && desktop.talk.undoableTurn == nil)
    }

    @Test("Show Only offers no Undo, and says why [control:desktop-undo-show]")
    func showOnly() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        desktop.reset()
        mac.ask.services.assistant.setShowOnly(true)
        let view = VStack { DesktopTalkView(mac: mac, desktop: desktop) }.padding(16).frame(width: 560)
        let text = try visibleText(of: view, expecting: ["Grid", "Done", "Undo"])
        #expect(text.contains("Done") && text.lacks("Undo"), "\(text)")
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(!desktop.awaitsApproval && suite.windows.pressed == ["Grid"])
        #expect(desktop.noticeLine(on: mac)?.text == "Only Point, Never Press is on, so Vetro takes nothing back.")
    }

    @Test("With only pointing, a typed undo opens no card for the window and says why [control:desktop-undo-point]")
    func typedUndoWithOnlyPointing() async throws {
        let mac = try makeMac(for: .window, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: Kind.window.request, on: mac)
        await desktop.approveShown(on: mac)
        try #require(desktop.talk.lastMove != nil)
        desktop.reset()
        mac.showAskTargetsOnly(true)
        desktop.words = "undo"
        await desktop.find(on: mac)
        if case .window = desktop.phase { Issue.record("A card that cannot work is open") }
        #expect(desktop.noticeLine(on: mac)?.text == DesktopPreferences.noWayBack)
    }

    @Test("Undo goes back to the app also when a different kind of request is chosen [control:desktop-undo-mode]")
    func otherMode() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .app, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Open Notes", on: mac)
        await desktop.approveShown(on: mac)
        #expect(desktop.talk.undoableTurn != nil, "\(desktop.phase)")
        desktop.reset()
        desktop.mode = .menus
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        guard case .bringForward = desktop.phase else {
            Issue.record("No way back, found \(desktop.phase)")
            return
        }
    }

    @Test("The row says Done with the button Undo")
    func row() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approveShown(on: mac)
        desktop.reset()
        let view = VStack { DesktopTalkView(mac: mac, desktop: desktop) }.padding(16).frame(width: 560)
        let text = try visibleText(of: view, expecting: ["Grid", "Done", "Undo"])
        #expect(text.showsAll, "\(text)")
    }
}

extension DesktopUndoButtonTests {
    @Test("The Undo of an earlier step gives the last step no button [control:desktop-undo-earlier]")
    func earlierStep() async throws {
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let mac = try makeMac(for: .toggle, DesktopAskTests.ScreenFixture(id: 4, title: "Letter"))
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                if windows.pressed.last == "Grid" {
                    windows.edit("AXCheckBox") { $0.number = $0.number == 1 ? 0 : 1 }
                } else {
                    windows.edit("AXTextField") { $0.title = "Results" }
                }
            }
        }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "scroll down then Turn on Grid then Click Preview", on: mac)
        await desktop.approveShown(on: mac)
        for _ in 0 ..< 2 {
            await desktop.next(on: mac)
            await desktop.approveShown(on: mac)
        }
        #expect(desktop.talk.undo.count == 2 && desktop.talk.undoableTurn == nil, "\(desktop.phase)")
        #expect(desktop.talk.conversation.turns.last?.result == .done, "\(desktop.phase)")
        desktop.reset()
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        await desktop.approveShown(on: mac)
        #expect(suite.windows.pressed == ["Grid", "Preview", "Grid"], "\(desktop.phase)")
        #expect(desktop.talk.undo.count == 1 && desktop.talk.undoableTurn == nil)
    }
}
