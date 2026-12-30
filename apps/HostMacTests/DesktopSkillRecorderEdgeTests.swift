import CoreGraphics
import Foundation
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
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.03) } }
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
            let key: (UInt16, String?, Bool) -> Void = { code, chars, shortcut in
                let input = DesktopSkillRecorder.HardwareInput.keyDown(
                    source: 0,
                    keyCode: code,
                    characters: chars,
                    hasShortcutModifiers: shortcut
                )
                mac.ask.services.desktop.talk.recorder.enqueueHardwareInput(input, on: mac)
            }
            struct CaretCase {
                let name: String
                let noteText: String
                let midEdit: () -> Void
            }
            let cases: [CaretCase] = [
                .init(name: "Caret Mid Insert", noteText: "alphbetaa") { key(123, nil, false) },
                .init(name: "Caret Forward Delete", noteText: "alphbeta") {
                    key(123, nil, false)
                    key(117, nil, false)
                },
                .init(name: "Cmd Left Prefix", noteText: "betaalpha") { key(123, nil, true) },
                .init(name: "Shortcut Flush Caret Edit", noteText: "alpbetaa") {
                    key(1, "s", true)
                    key(123, nil, false)
                    key(51, nil, false)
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
                    source: 0,
                    keyCode: 0,
                    characters: String(ch),
                    hasShortcutModifiers: false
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
