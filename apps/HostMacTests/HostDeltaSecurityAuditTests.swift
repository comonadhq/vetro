import AskEngine
import AVFAudio
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Host Delta Security Audit Regression Tests", .serialized, .timeLimit(.minutes(1)))
struct HostDeltaSecurityAuditTests {
    private let suite = DesktopAskTests()

    @Test("Immediate click target fails closed on foreign PID and missing AXWindow ancestor")
    func immediateClickTargetRejectsForeignPIDAndMissingWindow() throws {
        let front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let reader = AccessibilityReader(port: suite.windows)

        suite.windows.show([FakePart(
            role: "AXGroup",
            title: "Overlay",
            parts: [.button("Allow").placed(x: 100, y: 100)]
        )])
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.show([.window("Prompt", [.button("Allow").placed(x: 100, y: 100)])])
        let buttonEl = try #require(suite.windows.state.withLock {
            $0.parts.first { $0.value.title == "Allow" }?.key
        })
        suite.windows.state.withLock { $0.elementPIDs[buttonEl] = FakeJobWindows.processID + 100 }
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.state.withLock { $0.elementPIDs.removeAll() }
        let valid = reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front)
        #expect(valid?.name == "Allow" && valid?.kind == .button)
    }

    private func focusTextField(in recorderSuite: DesktopSkillRecorderTests, parts: [FakePart]) throws {
        recorderSuite.windows.show([.window("Letter", parts)])
        let element = try #require(recorderSuite.windows.state.withLock {
            $0.parts.first { $0.value.role == "AXTextField" }?.key
        })
        recorderSuite.textFocus.state.withLock {
            $0.focused = FocusedElement(element: element, role: "AXTextField", subrole: nil, isEditable: true)
        }
    }

    @Test("Watch-and-Learn keyboard capture rejects web-area and modal-sheet fields")
    func skillRecorderRejectsWebAreaAndModalTyping() async throws {
        let recorderSuite = DesktopSkillRecorderTests()
        try await recorderSuite.withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            let webField = FakePart(
                role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 100, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [FakePart(role: "AXWebArea", parts: [webField])])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "a", modifiers: [], on: mac
            ) == nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "a", hasShortcutModifiers: false, on: mac
            )
            #expect(!recorder.canFinishRecording && recorder.typingBuffer.isEmpty)

            let sheetField = FakePart(
                role: "AXTextField", title: "Reason", frame: CGRect(x: 100, y: 120, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [FakePart(role: "AXSheet", parts: [sheetField])])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "b", modifiers: [], on: mac
            ) == nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "b", hasShortcutModifiers: false, on: mac
            )
            #expect(!recorder.canFinishRecording && recorder.typingBuffer.isEmpty)

            let nativeField = FakePart(
                role: "AXTextField", title: "Subject", frame: CGRect(x: 100, y: 140, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [nativeField])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "c", modifiers: [], on: mac
            ) != nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "c", hasShortcutModifiers: false, on: mac
            )
            #expect(await recorder.finishForReview(named: "Subject Entry", on: mac))
            let actions = recorder.draft?.steps.map(\.action) ?? []
            #expect(actions.count == 2 && actions.first == .openApp(bundleID: "com.example.letter", appName: "Letter"))
            if case let .typeSlot(_, field) = actions.last {
                #expect(field == "Subject")
            } else {
                Issue.record("Expected typeSlot step, got \(actions)")
            }
        }
    }
}
