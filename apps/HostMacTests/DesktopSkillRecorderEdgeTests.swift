import AppKit
import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopSkillRecorderTests {
    @Test("Enqueue-time click capture preserves swapped buttons, ignores AXMenuItem, and separates same-name fields")
    func enqueueCaptureMenuFilterAndSameNameFields() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))
            windows.show([.window("Letter", [
                .button("Preview").placed(x: 100, y: 100),
                .button("Inspect").placed(x: 100, y: 180)
            ])])
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.005) } }
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 190)), on: mac)
            windows.show([.window("Letter", [
                .button("Export").placed(x: 100, y: 180)
            ])])
            #expect(await recorder.finishForReview(named: "Swapped Button", on: mac))
            windows.state.withLock { $0.beforeScreenPart = nil }
            let swapped = try #require(recorder.draft)
            #expect(swapped.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Preview"),
                .press(name: "Inspect")
            ])
            recorder.cancel()

            #expect(recorder.start(on: mac))
            windows.show([.window("Letter", [
                FakePart(
                    role: "AXMenuItem",
                    title: "Reload Page",
                    frame: CGRect(x: 100, y: 100, width: 120, height: 24)
                ),
                FakePart(role: "AXTextField", title: "Tag", frame: CGRect(x: 100, y: 180, width: 120, height: 24)),
                FakePart(role: "AXTextField", title: "Tag", frame: CGRect(x: 100, y: 240, width: 120, height: 24))
            ])])
            let tagFields = windows.state.withLock { state in
                state.parts.filter { $0.value.title == "Tag" }.map(\.key)
                    .sorted { (state.frames[$0]?.minY ?? 0) < (state.frames[$1]?.minY ?? 0) }
            }
            try #require(tagFields.count == 2)
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            await recorder.drainHardwareInput()
            #expect(recorder.state == .recording(steps: 0, skippedSensitive: 0, lastStep: nil))

            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: tagFields[0], role: "AXTextField", subrole: nil, isEditable: true)
            }
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 190), on: mac)
            await typeHardware("first", finishReturn: false, on: mac)
            textFocus.state.withLock {
                $0.focused = FocusedElement(element: tagFields[1], role: "AXTextField", subrole: nil, isEditable: true)
            }
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 250), on: mac)
            await typeHardware("second", finishReturn: false, on: mac)
            #expect(await recorder.finishForReview(named: "Same Name Fields", on: mac))
            let sameName = try #require(recorder.draft)
            #expect(sameName.steps.count == 3 && sameName.slots.count == 2)
        }
    }

    @Test("Select-all replacement overwrites prior text while non-destructive shortcuts keep incremental text")
    func selectAllReplacementVsIncrementalShortcuts() async throws {
        try await withHost { mac, _, _ in
            windows.show([.window("Letter", [
                FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 100, width: 140, height: 24)),
                FakePart(role: "AXTextField", title: "Note", frame: CGRect(x: 100, y: 160, width: 140, height: 24))
            ])])
            let titleEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Title" }?.key })
            let noteEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Note" }?.key })
            let key: (UInt16, String?, Bool) -> Void = { code, chars, shortcut in
                let input = DesktopSkillRecorder.HardwareInput.keyDown(
                    source: 0,
                    keyCode: code,
                    characters: chars,
                    hasShortcutModifiers: shortcut
                )
                mac.ask.services.desktop.talk.recorder.enqueueHardwareInput(input, on: mac)
            }
            struct MidEditCase {
                let name: String
                let noteText: String
                let midEdit: () -> Void
            }
            let cases: [MidEditCase] = [
                .init(name: "Direct Replace", noteText: "beta") { key(0, "a", true) },
                .init(name: "Flushed Replace", noteText: "beta") {
                    key(124, nil, true)
                    key(0, "a", true)
                    key(51, nil, false)
                },
                .init(name: "Cut Replace", noteText: "beta") {
                    key(0, "a", true)
                    key(7, "x", true)
                },
                .init(name: "Incremental Shortcut", noteText: "alphabeta") { key(124, nil, true) },
                .init(name: "Flushed Backspace", noteText: "alphbeta") {
                    key(124, nil, true)
                    key(51, nil, false)
                },
                .init(name: "Arrow Deselect", noteText: "alphabeta") {
                    key(0, "a", true)
                    key(124, nil, false)
                }
            ]
            for item in cases {
                let count = try await runMidEditCase(
                    name: item.name,
                    fields: (titleEl, noteEl),
                    noteText: item.noteText,
                    on: mac,
                    midEdit: item.midEdit
                )
                #expect(count == 1)
            }
        }
    }

    @Test("Caret arrow, forward-delete, and shortcut-flush edits keep demonstrated text accurate")
    func caretMovementAndMidLineEdits() async throws {
        try await withHost { mac, _, _ in
            windows.show([.window("Letter", [
                FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 100, width: 140, height: 24)),
                FakePart(role: "AXTextField", title: "Note", frame: CGRect(x: 100, y: 160, width: 140, height: 24))
            ])])
            let titleEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Title" }?.key })
            let noteEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Note" }?.key })
            let recorder = mac.ask.services.desktop.talk.recorder
            let key: (UInt16, String?, Bool) -> Void = { code, chars, shortcut in
                recorder.enqueueHardwareInput(
                    .keyDown(source: 0, keyCode: code, characters: chars, hasShortcutModifiers: shortcut), on: mac
                )
            }
            let chord: (NSEvent.ModifierFlags, UInt16, String, String) -> Void = { flags, code, chars, plain in
                guard let event = NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    characters: chars,
                    charactersIgnoringModifiers: plain,
                    isARepeat: false,
                    keyCode: code
                ) else { return }
                recorder.enqueueHardwareInput(DesktopAskWindow.recordedKeyInput(source: 0, event: event), on: mac)
            }
            let cases: [CaretCase] = [
                .init(name: "Caret Mid Insert", noteText: "alphbetaa") { key(123, nil, false) },
                .init(name: "Caret Forward Delete", noteText: "alphbeta") {
                    key(123, nil, false)
                    key(117, nil, false)
                },
                .init(name: "Cmd Left Prefix", noteText: "betaalpha") { key(123, nil, true) },
                .init(name: "Ctrl A Line Start", noteText: "betaalpha") { chord(.control, 0, "\u{01}", "a") },
                .init(name: "Cmd A Select All", noteText: "beta") { chord(.command, 0, "a", "a") },
                .init(name: "Ctrl B and K Kill", noteText: "alphbeta") {
                    chord(.control, 11, "\u{02}", "b")
                    chord(.control, 40, "\u{0B}", "k")
                },
                .init(name: "Shortcut Flush Caret Edit", noteText: "alpbetaa") {
                    key(1, "s", true)
                    key(123, nil, false)
                    key(51, nil, false)
                }
            ]
            for item in cases {
                let count = try await runMidEditCase(
                    name: item.name, fields: (titleEl, noteEl), noteText: item.noteText, on: mac, midEdit: item.midEdit
                )
                #expect(count == 1)
            }
        }
    }

    @Test("Shift/Option selection edits and pre-focused disappearing fields preserve accurate slots")
    func selectionModifiersAndDisappearingPreFocusedField() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            windows.show([.window("Letter", [
                FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 100, width: 140, height: 24)),
                FakePart(role: "AXTextField", title: "Note", frame: CGRect(x: 100, y: 160, width: 140, height: 24))
            ])])
            let titleEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Title" }?.key })
            let noteEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Note" }?.key })
            let sendKey: (UInt16, String?, DesktopSkillRecorder.KeyModifiers) -> Void = { code, chars, mods in
                let input = DesktopSkillRecorder.HardwareInput.keyDown(
                    source: 0,
                    keyCode: code,
                    characters: chars,
                    modifiers: mods
                )
                recorder.enqueueHardwareInput(input, on: mac)
            }

            // "ac" + Shift+Left + "b" == "ab" (replaces selected "c").
            #expect(recorder.start(on: mac))
            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: titleEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            for ch in "ac" { sendKey(0, String(ch), []) }
            sendKey(123, nil, [.shift])
            sendKey(0, "b", [])
            textFocus.state.withLock {
                $0.focused = FocusedElement(element: noteEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            for ch in "ab" { sendKey(0, String(ch), []) }
            #expect(await recorder.finishForReview(named: "Shift Replace", on: mac))
            #expect(try #require(recorder.draft).slots.count == 1)
            recorder.cancel()

            // "hello world" + Option+Backspace + "swift" == "hello swift".
            #expect(recorder.start(on: mac))
            textFocus.state.withLock {
                $0.focused = FocusedElement(element: titleEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            for ch in "hello world" { sendKey(0, String(ch), []) }
            sendKey(51, nil, [.option])
            for ch in "swift" { sendKey(0, String(ch), []) }
            textFocus.state.withLock {
                $0.focused = FocusedElement(element: noteEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            for ch in "hello swift" { sendKey(0, String(ch), []) }
            #expect(await recorder.finishForReview(named: "Option Word Delete", on: mac))
            #expect(try #require(recorder.draft).slots.count == 1)
        }
    }

    @Test("Typing in an already-focused field survives the field disappearing before queue drain")
    func preFocusedDisappearingFieldPreservesTypingStep() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            windows.show([.window("Letter", [
                FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 100, width: 140, height: 24))
            ])])
            let titleEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Title" }?.key })
            #expect(recorder.start(on: mac))
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.005) } }
            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: titleEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 300, y: 300)), on: mac)
            for ch in "urgent" {
                recorder.enqueueHardwareInput(
                    .keyDown(source: 0, keyCode: 0, characters: String(ch), hasShortcutModifiers: false),
                    on: mac
                )
            }
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 36, characters: "\r", hasShortcutModifiers: false),
                on: mac
            )
            windows.show([.window("Letter", [.button("Done").placed(x: 100, y: 100)])])
            #expect(await recorder.finishForReview(named: "Disappearing Field", on: mac))
            windows.state.withLock { $0.beforeScreenPart = nil }
            let vanished = try #require(recorder.draft)
            #expect(vanished.steps.contains { $0.action == .typeSlot(slotID: "title", field: "Title") })
        }
    }

    @Test("Stale fallback screen read from a cancelled recording never clears a restarted recording's target")
    func staleFallbackReadPreservesRestartedRecordingTarget() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            windows.show([.window("Letter", [
                FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 100, width: 140, height: 24))
            ])])
            let titleEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Title" }?.key })
            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: titleEl, role: "AXTextField", subrole: nil, isEditable: true)
            }
            #expect(recorder.start(on: mac))

            let (entered, markEntered) = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            let armed = Mutex(true)
            windows.state.withLock {
                $0.beforeScreenPart = {
                    let shouldBlock = armed.withLock { flag -> Bool in
                        defer { flag = false }
                        return flag
                    }
                    guard shouldBlock else { return }
                    markEntered.finish()
                    release.wait()
                }
            }
            defer {
                windows.state.withLock { $0.beforeScreenPart = nil }
                release.signal()
            }

            let stale = Task {
                await recorder.recordHardwareKey(
                    source: 0, keyCode: 0, characters: "x", hasShortcutModifiers: false, on: mac
                )
            }
            for await _ in entered {}

            recorder.cancel()
            #expect(recorder.start(on: mac))
            let front = try #require(mac.frontmostAppObserver.frontApp())
            for ch in "fresh" {
                await recorder.recordHardwareKey(
                    DesktopSkillRecorder.QueuedKey(
                        front: front,
                        field: titleEl,
                        fieldName: "Title",
                        keyCode: 0,
                        characters: String(ch),
                        modifiers: []
                    ),
                    on: mac
                )
            }
            release.signal()
            await stale.value

            #expect(await recorder.finishForReview(named: "Fresh Recording", on: mac))
            let draft = try #require(recorder.draft)
            #expect(draft.steps.contains { $0.action == .typeSlot(slotID: "title", field: "Title") })
        }
    }

    @Test("Sheet-opening clicks are preserved, sheet-interior clicks stay skipped, and AXSearchField typing records")
    func sheetOpeningClickAndSearchFieldTyping() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))
            windows.show([.window("Letter", [
                .button("Export…").placed(x: 100, y: 100)
            ])])
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.005) } }
            defer { windows.state.withLock { $0.beforeScreenPart = nil } }

            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            windows.show([.window("Letter", [
                .button("Export…").placed(x: 100, y: 100),
                .sheet([.button("Save").placed(x: 100, y: 180)])
            ])])
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 190)), on: mac)
            #expect(await recorder.finishForReview(named: "Open Sheet", on: mac))
            let sheetDraft = try #require(recorder.draft)
            #expect(sheetDraft.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Export…")
            ])
            recorder.cancel()

            windows.state.withLock { $0.beforeScreenPart = nil }
            windows.show([.window("Letter", [
                FakePart(role: "AXSearchField", title: "Find", frame: CGRect(x: 100, y: 100, width: 140, height: 24))
            ])])
            let searchEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Find" }?.key })
            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: searchEl, role: "AXSearchField", subrole: nil, isEditable: true)
            }
            #expect(recorder.start(on: mac))
            for ch in "notes" {
                recorder.enqueueHardwareInput(
                    .keyDown(source: 0, keyCode: 0, characters: String(ch), hasShortcutModifiers: false),
                    on: mac
                )
            }
            #expect(await recorder.finishForReview(named: "Search Notes", on: mac))
            let searchDraft = try #require(recorder.draft)
            #expect(searchDraft.steps.contains { $0.action == .typeSlot(slotID: "find", field: "Find") })
        }
    }

    @Test("Queued scroll events behind a slow scan keep their enqueue timestamps and avoid coalescing")
    func queuedScrollTimestampsAvoidCoalescingBehindSlowScan() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            windows.show([.window("Letter", [.button("Export…").placed(x: 100, y: 100)])])
            let (entered, markEntered) = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            let armed = Mutex(true)
            windows.state.withLock {
                $0.beforeScreenPart = {
                    let block = armed.withLock { flag -> Bool in
                        defer { flag = false }
                        return flag
                    }
                    guard block else { return }
                    markEntered.finish()
                    release.wait()
                }
            }
            defer {
                windows.state.withLock { $0.beforeScreenPart = nil }
                release.signal()
            }

            #expect(recorder.start(on: mac))
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            for await _ in entered {}

            let base = ContinuousClock.now
            recorder.enqueueHardwareInput(.scroll(source: 0, down: true, timestamp: base), on: mac)
            recorder.enqueueHardwareInput(
                .scroll(source: 0, down: true, timestamp: base + .milliseconds(750)),
                on: mac
            )
            release.signal()

            #expect(await recorder.finishForReview(named: "Double Scroll", on: mac))
            let draft = try #require(recorder.draft)
            #expect(draft.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Export…"),
                .scroll(down: true),
                .scroll(down: true)
            ])
        }
    }

    @Test("In-place button title change after click preserves the pre-click captured name")
    func inPlaceTitleChangePreservesCapturedName() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            windows.show([.window("Letter", [.button("Play").placed(x: 100, y: 100)])])
            let playEl = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Play" }?.key })
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.005) } }
            defer { windows.state.withLock { $0.beforeScreenPart = nil } }

            #expect(recorder.start(on: mac))
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            windows.state.withLock { $0.parts[playEl]?.title = "Pause" }

            #expect(await recorder.finishForReview(named: "Toggle Play", on: mac))
            let draft = try #require(recorder.draft)
            #expect(draft.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Play")
            ])
        }
    }

    private struct CaretCase {
        let name: String
        let noteText: String
        let midEdit: () -> Void
    }

    private func runMidEditCase(
        name: String,
        fields: (first: AccessibilityElement, second: AccessibilityElement),
        noteText: String,
        on mac: HostSessionController,
        midEdit: () -> Void
    ) async throws -> Int {
        let recorder = mac.ask.services.desktop.talk.recorder
        #expect(recorder.start(on: mac))
        let focusField: (AccessibilityElement) -> Void = { el in
            textFocus.state.withLock {
                $0.failure = nil
                $0.focused = FocusedElement(element: el, role: "AXTextField", subrole: nil, isEditable: true)
            }
        }
        let enqueueText: (String) -> Void = { text in
            for ch in text {
                let input = DesktopSkillRecorder.HardwareInput.keyDown(
                    source: 0, keyCode: 0, characters: String(ch), hasShortcutModifiers: false
                )
                recorder.enqueueHardwareInput(input, on: mac)
            }
        }
        focusField(fields.first)
        enqueueText("alpha")
        midEdit()
        enqueueText("beta")
        focusField(fields.second)
        enqueueText(noteText)
        #expect(await recorder.finishForReview(named: name, on: mac))
        let count = try #require(recorder.draft).slots.count
        recorder.cancel()
        return count
    }
}
