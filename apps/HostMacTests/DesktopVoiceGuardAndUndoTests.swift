import ApplicationServices
import AskEngine
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Desktop voice safety guards, scroll magnitudes and session undo", .serialized, .timeLimit(.minutes(1)))
struct DesktopVoiceGuardAndUndoTests {
    private let suite = DesktopAskTests()

    private func scrollWindow(position: Double = 0.5, extra: [FakePart] = []) {
        let bar = FakePart(role: "AXScrollBar", number: position, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        suite.windows.show([FakePart(
            role: "AXWindow", title: "List", frame: CGRect(x: 0, y: 0, width: 600, height: 400), parts: [bar] + extra
        )])
    }

    @Test("Scroll magnitudes map to distinct scroll bar targets", arguments: [
        ("scroll down a little", 0.57),
        ("scroll up a little", 0.43),
        ("scroll down a lot", 0.85),
        ("page down", 0.85),
        ("scroll to bottom", 1.0),
        ("scroll to top", 0.0)
    ] as [(String, Double)])
    func scrollMagnitudes(request: String, expected: Double) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        scrollWindow(position: 0.5)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: request, on: mac)
        guard case let .scroll(start, target) = desktop.phase else {
            Issue.record("Expected scroll for \(request), got \(desktop.phase)")
            return
        }
        #expect(abs(start - 0.5) < 0.001)
        #expect(abs(target - expected) < 0.001, "Expected \(expected), got \(target)")
    }

    @Test("Raw chords always ask while spoken reversible navigation runs unasked [prop:voice-safe-navigation]")
    func rawChordsAndNavigationSafetySplit() async throws {
        let menus = FakeMenus([
            FakeItem("View", items: [FakeItem("Reload Page")]),
            FakeItem("Window", items: [FakeItem("Show Next Tab"), FakeItem("Minimize")]),
            FakeItem("File", items: [FakeItem("Close Tab"), FakeItem("Close Window")]),
            FakeItem("Edit", items: [FakeItem("Paste"), FakeItem("Cut"), FakeItem("Delete")])
        ])
        let mac = try suite.makeFreeMac(menus: menus)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        for chord in ["press command r", "now press command r"] {
            await desktop.take(utterance: chord, on: mac)
            #expect(desktop.awaitsApproval && menus.pressed.isEmpty, "\(chord)")
            desktop.reset()
        }
        await desktop.take(utterance: "reload page then press command r", on: mac)
        #expect(desktop.awaitsApproval && menus.pressed == ["Reload Page"])
        await desktop.take(utterance: "and then press command r", on: mac)
        #expect(desktop.remaining.count == 1)
        await desktop.approveMenu(on: mac)
        #expect(desktop.awaitsApproval && menus.pressed == ["Reload Page", "Reload Page"])
        desktop.reset()

        for safe in ["reload page", "now reload page", "next tab", "minimize window"] {
            await desktop.take(utterance: safe, on: mac)
            desktop.reset()
        }
        let expected = ["Reload Page", "Reload Page", "Reload Page", "Reload Page", "Show Next Tab", "Minimize"]
        #expect(menus.pressed == expected)

        for guarded in ["close tab", "Menu Close Window", "Menu Paste", "Menu Cut", "Menu Delete"] {
            await desktop.take(utterance: guarded, on: mac)
            #expect(desktop.phase != .ended(.done), "\(guarded): \(desktop.phase)")
            desktop.reset()
        }
        #expect(menus.pressed == expected)
    }

    @Test("Multi-step dictation preserves literal self-correction words")
    func multiStepDictationPreservesActually() throws {
        let steps = try DesktopPlan.make("Open Notes then type I actually like this").steps.map(\.value)
        #expect(steps == ["Open Notes", "Dictate “I actually like this”"])
    }

    @Test("Same-app focused window drift stops typing and navigation menus [prop:voice-focus-takeover]")
    func focusedWindowDriftStopsTypingAndMenus() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let search = FakePart(
            role: "AXTextField",
            title: "Search",
            frame: CGRect(x: 100, y: 200, width: 90, height: 20)
        )
        suite.windows.show([
            .window("First", [.button("Preview").placed(x: 100, y: 100), search]),
            .window("Second", [.button("Other").placed(x: 500, y: 500)])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Type hello into Search", on: mac)
        #expect(desktop.awaitsApproval)
        suite.windows.focus { $0.title == "Second" }
        await desktop.approve(on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(suite.windows.state.withLock { $0.typed }.isEmpty)

        let menus = FakeMenus([FakeItem("Window", items: [FakeItem("Show Next Tab")])])
        let windowA = AccessibilityElement(AXUIElementCreateApplication(901))
        let windowB = AccessibilityElement(AXUIElementCreateApplication(902))
        menus.state.withLock { $0.focusedWindow = windowA }
        let menuMac = try suite.makeMac(menus: menus)
        menuMac.turnAsk(true)
        let menuDesktop = menuMac.ask.services.desktop
        defer { menuDesktop.reset() }
        await menuDesktop.take(utterance: "next tab", on: menuMac)
        #expect(menuDesktop.awaitsApproval)
        menus.state.withLock { $0.focusedWindow = windowB }
        await menuDesktop.approveMenu(on: menuMac)
        #expect(menuDesktop.phase == .ended(.changed) && menus.pressed.isEmpty)

        menus.state.withLock { $0.focusedWindow = nil }
        let app = try FrontmostAppBundleID("com.example.letter")
        let nextTab = try MenuCommandName(app: app, path: ["Window", "Show Next Tab"])
        let front = try FrontApp(
            processID: FakeMenus.processID,
            app: MenuApp(bundleID: app, name: "Letter"),
            opensWebPages: false
        )
        let reader = AccessibilityReader(port: menus)
        if case let .ready(prepared) = await reader.prepare(nextTab, in: front) {
            menus.state.withLock { $0.focusedWindow = windowA }
            #expect(prepared.refusal() == .appNotInFront)
            #expect(prepared.perform() == .appNotInFront)
        } else {
            Issue.record("Expected ready preparation with nil focus")
        }
        menus.state.withLock { $0.focusedWindowFailure = .notAllowed }
        if case .refused(.accessNeeded) = await reader.prepare(nextTab, in: front) {
        } else {
            Issue.record("Expected accessNeeded when focusedWindow read fails")
        }
    }

    @Test("Hardware takeover stops the final executing step even with empty remaining")
    func hardwareTakeoverStopsFinalStep() throws {
        let mac = try suite.makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try desktop.beginLinked(DesktopAsk.Request(#require(suite.front.front), words: "Next Page"), on: mac)
        desktop.phase = .acting

        let handler = try #require(desktop.takeoverHandler(on: mac))
        handler(42)
        #expect(desktop.phase == .acting)
        handler(0)
        #expect(desktop.phase == .ended(.changed))
    }

    @Test("Double Escape within one second halts voice work while spaced presses do not")
    func doubleEscapeEmergencyHalt() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        await desktop.take(utterance: "Click Preview", on: mac)
        #expect(desktop.awaitsApproval)

        let t0 = ContinuousClock.now
        #expect(!desktop.handleHardwareEscape(at: t0))
        #expect(!desktop.handleHardwareEscape(at: t0 + .milliseconds(1500)))
        #expect(desktop.talk.isOn && desktop.awaitsApproval)

        #expect(desktop.handleHardwareEscape(at: t0 + .milliseconds(2000)))
        #expect(!desktop.talk.isOn && !desktop.awaitsApproval)
        #expect(desktop.talk.notice == .missed("Stopped by double Escape."))
    }

    @Test("Spoken undo reverses two distinct steps LIFO including edge scroll restore")
    func spokenUndoReversesTwoStepsAndEdgeScroll() async throws {
        let mac = try suite.makeFreeMac()
        scrollWindow(position: 0.5, extra: [.box("Grid", 0).placed(x: 100, y: 100)])
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.edit("AXCheckBox") { $0.number = $0.number == 1 ? 0 : 1 }
            }
        }
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "scroll to bottom", on: mac)
        #expect(suite.windows.state.withLock { $0.scrolls } == [1.0])
        await desktop.take(utterance: "Turn on Grid", on: mac)
        #expect(desktop.talk.undo.count == 2)

        await desktop.take(utterance: "undo that", on: mac)
        #expect(suite.windows.pressed == ["Grid", "Grid"])
        #expect(desktop.talk.undo.count == 1)

        await desktop.take(utterance: "undo that", on: mac)
        #expect(suite.windows.state.withLock { $0.scrolls } == [1.0, 0.5])
        #expect(desktop.talk.undo.isEmpty)

        await desktop.take(utterance: "undo that", on: mac)
        #expect(suite.windows.pressed == ["Grid", "Grid"])
        #expect(desktop.phase == .idle && desktop.words.isEmpty && desktop.talk.notice != nil)

        await desktop.take(utterance: "open Notes actually undo that", on: mac)
        #expect(suite.windows.state.withLock { $0.scrolls } == [1.0, 0.5])
        #expect(suite.windows.pressed == ["Grid", "Grid"] && desktop.words.isEmpty)
    }

    @Test("Keyboard undo restores active window move and refuses stale window switches [prop:voice-undo-clear]")
    func activeWindowUndoStaleChecksAndLockClear() async throws {
        let fixture = DesktopAskTests.ScreenFixture(id: 4, title: "Letter")
        let mac = try suite.makeMac(windowServices: HostWindowServices(port: fixture.port, displays: fixture.areas))
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        let window = try #require(fixture.port.windows(of: FakeJobWindows.processID).first)
        suite.windows.state.withLock { $0.focused = window.element }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Tile this window left", on: mac)
        #expect(desktop.talk.undo.count == 1)
        guard case .window(_, restore: true) = desktop.phase else {
            Issue.record("Expected active window restore state, got \(desktop.phase)")
            return
        }
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(desktop.phase == .restoredWindow && desktop.talk.undo.isEmpty)
        #expect(fixture.port.frame(4) == fixture.original)

        desktop.reset()
        suite.windows.state.withLock { $0.focused = nil }
        suite.windows.show([
            .window("First", [.box("Grid", 0).placed(x: 100, y: 100)]),
            .window("Second", [.box("Grid", 1).placed(x: 200, y: 100)])
        ])
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.edit("AXCheckBox") { $0.number = $0.number == 1 ? 0 : 1 }
            }
        }
        defer { suite.windows.state.withLock { $0.afterPress = nil } }

        await desktop.take(utterance: "Turn on Grid", on: mac)
        #expect(desktop.talk.undo.count == 1)
        suite.windows.focus { $0.title == "Second" }
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(suite.windows.pressed == ["Grid"])
        #expect(desktop.talk.undo.isEmpty)

        suite.windows.focus { $0.title == "First" }
        suite.windows.edit("AXCheckBox") { $0.number = 0 }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        #expect(desktop.talk.undo.count == 1 && !desktop.talk.isOn && desktop.phase == .ended(.done))

        suite.power.setScreenLocked(true)
        try await suite.waitUntil { desktop.talk.undo.isEmpty }
        suite.power.setScreenLocked(false)
        #expect(desktop.talk.undo.isEmpty)
    }
}

@MainActor
@Suite("Desktop undo identity, cancellation and localization", .serialized, .timeLimit(.minutes(1)))
struct DesktopUndoHardeningTests {
    private let suite = DesktopAskTests()

    @Test("Cancelled undo review retains the ledger entry until approved")
    func cancelledUndoRetainsLedgerEntry() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        suite.windows.show([.window("Letter", [.box("Grid", 0).placed(x: 100, y: 100)])])
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.edit("AXCheckBox") { $0.number = $0.number == 1 ? 0 : 1 }
            }
        }
        defer { suite.windows.state.withLock { $0.afterPress = nil } }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approve(on: mac)
        #expect(desktop.talk.undo.count == 1)

        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(desktop.awaitsApproval && desktop.talk.undo.count == 1)

        desktop.cancel()
        #expect(desktop.talk.undo.count == 1)

        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        await desktop.approve(on: mac)
        #expect(desktop.talk.undo.isEmpty)

        suite.windows.show([
            .window("First", [.box("Grid", 0).placed(x: 100, y: 100)]),
            .window("Second", [.box("Grid", 1).placed(x: 200, y: 100)])
        ])
        await desktop.take(utterance: "Turn on Grid", on: mac)
        await desktop.approve(on: mac)
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(desktop.awaitsApproval)
        desktop.pause(on: mac)
        await desktop.take(utterance: "and then scroll down", on: mac)
        #expect(desktop.remaining.isEmpty)
        suite.windows.focus { $0.title == "Second" }
        await desktop.resume(on: mac)
        #expect(!desktop.awaitsApproval && desktop.talk.undo.isEmpty)
        for dictated in [
            "Now type I actually undo that", "Now dictate I actually undo that",
            "Now I'd like to dictate I actually undo that", "Please now dictate I actually undo that",
            "Now please also type I actually undo that"
        ] { #expect(!desktop.isSingleSessionUndo(dictated), "\(dictated)") }
        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        suite.windows.state.withLock { $0.focused = nil }
        suite.windows.show([FakePart(
            role: "AXWindow", title: "List", frame: CGRect(x: 0, y: 0, width: 600, height: 400), parts: [bar]
        )])
        await desktop.take(utterance: "scroll to bottom", on: mac)
        await desktop.approveScroll(on: mac)
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        desktop.pause(on: mac)
        await desktop.take(utterance: "and then scroll down", on: mac)
        #expect(desktop.isPaused && desktop.remaining.isEmpty && desktop.talk.undo.count == 1)
    }

    @Test("Toggle undo preserves element identity across same-named switches and aborts on suspended cancel")
    func toggleIdentityAndSuspendedCancel() async throws {
        let mac = try suite.makeFreeMac()
        suite.windows.show([.window("Letter", [.box("Grid", 0).placed(x: 100, y: 100)])])
        let firstElement = try #require(suite.windows.state.withLock { state in
            state.parts.first { $0.value.role == "AXCheckBox" }?.key
        })
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.state.withLock { $0.parts[firstElement]?.number = 1 }
            }
        }
        defer {
            suite.windows.state.withLock {
                $0.afterPress = nil
                $0.beforeScreenPart = nil
            }
        }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Turn on Grid", on: mac)
        #expect(desktop.talk.undo.count == 1 && suite.windows.pressed == ["Grid"])

        suite.windows.state.withLock { state in
            state.parts[firstElement]?.number = 0
            if let window = state.windows.first {
                let duplicate = AccessibilityElement(AXUIElementCreateApplication(state.nextID))
                state.nextID += 1
                state.parts[duplicate] = WindowPart(
                    element: duplicate,
                    role: "AXCheckBox",
                    title: "Grid",
                    number: 1,
                    isEnabled: true
                )
                state.frames[duplicate] = CGRect(x: 100, y: 180, width: 80, height: 24)
                state.parents[duplicate] = window
                state.parts[window]?.children.append(duplicate)
            }
        }
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(suite.windows.pressed == ["Grid"] && desktop.talk.undo.isEmpty)

        suite.windows.show([.window("Letter", [.box("Grid", 0).placed(x: 100, y: 100)])])
        let nextElement = try #require(suite.windows.state.withLock { state in
            state.parts.first { $0.value.role == "AXCheckBox" }?.key
        })
        suite.windows.state.withLock { state in
            state.afterPress = { [windows = suite.windows] in
                windows.state.withLock { $0.parts[nextElement]?.number = 1 }
            }
        }
        await desktop.take(utterance: "Turn on Grid", on: mac)
        #expect(desktop.talk.undo.count == 1 && suite.windows.pressed == ["Grid", "Grid"])

        suite.windows.state.withLock { state in
            state.beforeScreenPart = {
                Task { @MainActor in desktop.cancel() }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(suite.windows.pressed == ["Grid", "Grid"])
    }

    @Test("Text undo verifies field edit state and finds localized Undo menu titles")
    func textUndoProvenanceAndLocalizedMenus() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let field = FakePart(
            role: "AXTextField",
            title: "Search",
            frame: CGRect(x: 100, y: 120, width: 120, height: 24)
        )
        suite.windows.show([.window("Letter", [field])])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Type hello into Search", on: mac)
        let beforeLook = try #require(desktop.request?.look)
        await desktop.approve(on: mac)
        #expect(desktop.talk.undo.count == 1)

        let fieldElement = try #require(suite.windows.state.withLock { $0.fieldStates.keys.first })
        let front = try #require(suite.front.front)
        #expect(await desktop.isPendingTextUndoValid(in: front, look: beforeLook, on: mac))
        suite.windows.state
            .withLock { $0.fieldStates[fieldElement] = .init(isFocused: false, characters: 99, caret: 99) }
        #expect(await !(desktop.isPendingTextUndoValid(in: front, look: beforeLook, on: mac)))
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(!desktop.awaitsApproval && desktop.talk.undo.isEmpty)
        #expect(suite.windows.state.withLock { !$0.rolesOfReadTexts.contains("AXTextField") })

        let app = try FrontmostAppBundleID("com.example.letter")
        let cmdZ = try MenuShortcut(modifiers: [.command], key: "Z")
        let validPaths: [[String]] = [
            ["Edit", "Undo"], ["Edit", "Undo Typing"], ["Bearbeiten", "Rückgängig"],
            ["Bearbeiten", "Eingabe widerrufen"], ["Édition", "Annuler la saisie"], ["編集", "入力を取り消す"]
        ]
        for path in validPaths {
            let row = try MenuCommandMatch(
                command: MenuCommandName(app: app, path: path),
                isAvailable: true,
                shortcut: cmdZ
            )
            #expect(DesktopAsk.matchingUndoMenu(in: [row]) == row, "\(path)")
        }
        let wrongDownload = try MenuCommandMatch(
            command: MenuCommandName(app: app, path: ["Fichier", "Annuler le téléchargement"]),
            isAvailable: true,
            shortcut: nil
        )
        let guarded = try MenuCommandMatch(
            command: MenuCommandName(app: app, path: ["Edit", "Undo Delete"]),
            isAvailable: true,
            shortcut: cmdZ
        )
        #expect(DesktopAsk.matchingUndoMenu(in: [wrongDownload]) == nil)
        #expect(DesktopAsk.matchingUndoMenu(in: [guarded]) == nil)
        #expect(DesktopAsk.undoSearchTerms(for: Locale(identifier: "de_DE")).prefix(2) == ["Widerrufen", "Rückgängig"])
        #expect(DesktopAsk.undoSearchTerms(for: Locale(identifier: "fr_FR")).first == "Annuler")
    }

    @Test("Prepared Undo press revalidates field state and Cmd+Z shortcut atomically at final gate")
    func preparedUndoAtomicFieldAndShortcutGuard() async throws {
        let app = try FrontmostAppBundleID("com.example.letter")
        let menus = FakeMenus([FakeItem("Edit", items: [FakeItem("Undo Typing", key: "Z")])])
        let guardedField = AccessibilityElement(AXUIElementCreateApplication(991))
        let expected = FieldEditState(isFocused: true, characters: 14, caret: 14)
        menus.state.withLock { $0.fieldStates[guardedField] = expected }
        let menuFront = try FrontApp(
            processID: FakeMenus.processID, app: MenuApp(bundleID: app, name: "Letter"), opensWebPages: false
        )
        let cmd = try MenuCommandName(app: app, path: ["Edit", "Undo Typing"])
        let cmdZ = try MenuShortcut(modifiers: [.command], key: "Z")
        let reader = AccessibilityReader(port: menus)
        guard case let .ready(press) = await reader.prepare(
            cmd, in: menuFront, requiringShortcut: cmdZ, requiringField: .init(element: guardedField, state: expected)
        ) else {
            Issue.record("Expected ready prepared Undo press")
            return
        }
        menus.state.withLock { $0.fieldStates[guardedField] = .init(isFocused: false, characters: 19, caret: 19) }
        #expect(press.refusal() == .commandNotFound && press.perform() == .commandNotFound)
        menus.state.withLock {
            $0.fieldStates[guardedField] = expected
            for key in $0.nodes.keys where $0.nodes[key]?.title == "Undo Typing" { $0.nodes[key]?.shortcut = .init() }
        }
        #expect(press.refusal() == .commandNotFound && press.perform() == .commandNotFound && menus.pressed.isEmpty)
        let afterRemoval = await reader.prepare(cmd, in: menuFront, requiringShortcut: cmdZ)
        if case .refused(.commandNotFound) = afterRemoval {
            #expect(DesktopAsk.isStaleUndoRefusal(.commandNotFound) && !DesktopAsk.isStaleUndoRefusal(.notResponding))
        } else {
            Issue.record("Expected prepare refusal after Cmd+Z removal")
        }
    }
}
