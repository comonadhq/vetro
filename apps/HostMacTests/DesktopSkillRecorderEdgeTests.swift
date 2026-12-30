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
}
