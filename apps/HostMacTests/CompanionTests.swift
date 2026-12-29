import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("An installed assistant on the Mac", .serialized, .timeLimit(.minutes(1)))
struct CompanionTests {
    @Test("Only the signed app passes the local installation check [control:host-companion-install]")
    func installed() {
        #expect(!CompanionApp.isInstalledApp(Bundle.main.bundleURL))
    }

    @Test("A phone opens the app, uses its shortcut and types only in the selected field [control:host-companion]")
    func command() async throws {
        let box = CGRect(x: 100, y: 150, width: 140, height: 22)
        let windows = FakeJobWindows([.window("Assistant", [
            FakePart(role: "AXTextField", title: "Command", frame: box, parts: [.text("Placeholder")])
        ])])
        let focus = FakeFocus()
        let front = FakeFrontmostAppObserver(initialBundleID: CompanionCommand.applicationID)
        front.frontmostProcessID = FakeJobWindows.processID
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID(CompanionCommand.applicationID), name: "Assistant"),
            opensWebPages: false
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                frontmostAppObserver: front, accessibilityPort: windows, textFocusPort: focus
            )
        )
        defer { Task { await harness.stop() } }
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        try await harness.send(.clientActivity(.foreground))
        let app = CompanionApp(open: { .opened }, isInFront: { $0 == FakeJobWindows.processID })
        harness.controller.ask = HostAskState(services: HostAskServices(settings: HostAskSettings(), companion: app))
        let mac = CompanionHarness(harness: harness, revision: revision)
        #expect(try await mac.send(.open) == .opened)
        let key = ShortcutKeyStroke(scancode: 49, modifiers: .control)
        #expect(try await mac.send(.shortcut(key)) == .shortcutSent)
        #expect(harness.injector.recordedActions().contains(.key(scancode: 49, isDown: true, modifiers: .control)))
        #expect(await !harness.controller.inputEngine.hasHeldInputs)
        try selectField(in: windows, focus: focus, box: box)
        let number: UInt32 = try await harness.awaitMessage {
            if case let .textFocus(.some(report)) = $0 { report.field } else { nil }
        }
        let words = try AskText("Open my calendar")
        #expect(try await mac.send(.insert(field: number + 1, words)) == .needsField)
        #expect(try await mac.send(.insert(field: number, words)) == .inserted)
        windows.cover()
        #expect(try await mac.send(.insert(field: number, words)) == .needsField)
        windows.cover { $0.role == "AXStaticText" }
        focus.state.withLock { $0.focused?.subrole = "AXSecureTextField" }
        #expect(try await mac.send(.insert(field: number, words)) == .needsField)
        focus.focus(82, frame: box)
        #expect(try await mac.send(.insert(field: number, words)) == .needsField)
        #expect(windows.state.withLock { $0.typed } == ["Command: Open my calendar"])
        #expect(!harness.injector.recordedActions().contains(.key(scancode: 36, isDown: true, modifiers: [])))
        let attempts = harness.injector.count()
        #expect(try await mac.send(.shortcut(key), revision: revision + 1) == .blocked)
        front.front = nil
        #expect(try await mac.send(.shortcut(key)) == .needsField)
        harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.send(.open) == .blocked)
        harness.powerPort.setScreenLocked(true)
        #expect(try await mac.send(.shortcut(key)) == .blocked)
        #expect(harness.injector.count() == attempts)
    }

    private func selectField(in windows: FakeJobWindows, focus: FakeFocus, box: CGRect) throws {
        let field = try #require(windows.state.withLock { $0.parts.first { $0.value.title == "Command" }?.key })
        windows.cover { $0.role == "AXStaticText" }
        focus.state.withLock {
            $0.focused = FocusedElement(
                element: field,
                role: "AXTextField",
                isEditable: true,
                frame: box
            )
        }
        focus.report()
    }
}

@MainActor
private struct CompanionHarness {
    let harness: BiometricUnlockTestHarness
    let revision: UInt64

    func send(_ command: CompanionCommand, revision other: UInt64? = nil) async throws -> CompanionResult {
        let id = UUID()
        try await harness.send(.device(.companion(id: id, revision: other ?? revision, command)))
        return try await harness.awaitMessage {
            if case .device(.companionResult(id, let result)) = $0 { result } else { nil }
        }
    }
}
