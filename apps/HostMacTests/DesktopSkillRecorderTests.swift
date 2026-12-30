import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

private final class StubTextFocusPort: TextFocusPort {
    struct State {
        var focused: FocusedElement?
        var failure: AccessibilityFailure?
    }

    let state = Mutex(State())

    func focusedElement(of _: Int32) throws(AccessibilityFailure) -> FocusedElement? {
        let current = state.withLock { $0 }
        if let failure = current.failure { throw failure }
        return current.focused
    }

    func watchFocus(
        of _: Int32,
        onChange _: @escaping @Sendable () -> Void
    ) throws(AccessibilityFailure) -> FocusWatch {
        FocusWatch {}
    }
}

@MainActor
@Suite("Watch-and-Learn Skill recorder on Host", .serialized, .timeLimit(.minutes(1)))
struct DesktopSkillRecorderTests {
    private let windows = FakeJobWindows([.window("Letter", [
        .button("Preview").placed(x: 100, y: 100),
        .button("Send").placed(x: 100, y: 180),
        FakePart(role: "AXCheckBox", title: "Grid", number: 0, frame: CGRect(x: 100, y: 260, width: 90, height: 24)),
        FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 320, width: 120, height: 24)),
        FakePart(role: "AXTextField", title: "Title", frame: CGRect(x: 100, y: 380, width: 120, height: 24))
    ])])
    private let power = UnlockTestPowerPort(initialLocked: false)
    private let front = FakeFrontmostAppObserver()
    private let textFocus = StubTextFocusPort()

    private func withHost(
        _ body: @MainActor (HostSessionController, UserDefaults, URL) async throws -> Void
    ) async throws {
        let suiteName = "vetro-recorder-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "vetro-recorder-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: folder)
        }
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let mac = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: .inMemory(),
            productivityServices: HostProductivityServices(
                frontmostAppObserver: front,
                accessibilityPort: windows,
                textFocusPort: textFocus
            ),
            powerServices: HostPowerServices(powerControlPort: power),
            askServices: HostAskServices(
                settings: HostAskSettings(defaults: defaults),
                defaults: defaults,
                skillFolder: folder
            )
        )
        mac.turnAsk(true)
        defer {
            mac.ask.services.desktop.talk.recorder.cancel()
            mac.ask.services.desktop.reset()
            mac.ask.services.panel.close()
        }
        try await body(mac, defaults, folder)
    }

    private func focusField(named title: String, subrole: String? = nil) {
        let element = windows.state.withLock { state in
            state.parts.first { $0.value.title == title }?.key
        }
        guard let element else { return }
        textFocus.state.withLock {
            $0.failure = nil
            $0.focused = FocusedElement(element: element, role: "AXTextField", subrole: subrole, isEditable: true)
        }
    }

    private func typeHardware(_ text: String, finishReturn: Bool = true, on mac: HostSessionController) async {
        let recorder = mac.ask.services.desktop.talk.recorder
        for char in text {
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: String(char), hasShortcutModifiers: false, on: mac
            )
        }
        if finishReturn {
            await recorder.recordHardwareKey(
                source: 0, keyCode: 36, characters: "\r", hasShortcutModifiers: false, on: mac
            )
        }
    }

    @Test("Hardware clicks, typing, scroll, and switch confirmation build a digest-verified skill")
    func hardwareCaptureSlotExtractionAndHandSave() async throws {
        try await withHost { mac, defaults, folder in
            let desktop = mac.ask.services.desktop
            let recorder = desktop.talk.recorder
            await desktop.take(utterance: "Watch this and learn", on: mac)
            #expect(recorder.isRecording)

            await recorder.recordHardwareMouseDown(source: 999, at: CGPoint(x: 120, y: 110), on: mac)
            #expect(recorder.state == .recording(steps: 0, skippedSensitive: 0, lastStep: nil))

            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 190), on: mac)

            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 270), on: mac)
            windows.edit("AXCheckBox") { $0.number = 1 }
            await recorder.recordHardwareMouseUp(source: 0, at: CGPoint(x: 120, y: 270), on: mac)

            focusField(named: "Search")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 330), on: mac)
            await typeHardware("Q3 Budget", on: mac)

            focusField(named: "Title", subrole: "AXSecureTextField")
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "s", hasShortcutModifiers: false, on: mac
            )

            focusField(named: "Title")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 390), on: mac)
            await typeHardware("q3 budget", on: mac)
            recorder.recordHardwareScroll(source: 0, down: true, on: mac)

            await desktop.take(utterance: "Done, call it Morning Review", on: mac)
            guard case let .reviewing(draft) = recorder.state else {
                Issue.record("Expected reviewing state, got \(recorder.state)")
                return
            }
            #expect(draft.steps.count == 6 && draft.slots.count == 1 && draft.slots.first?.occurrenceCount == 2)
            #expect(draft.skippedSensitiveCount == 2 && mac.ask.services.skills.added.isEmpty)

            let slotID = try #require(draft.slots.first?.id)
            recorder.renameSlot(id: slotID, to: "")
            recorder.renameSlot(id: slotID, to: "topic")
            #expect(recorder.draft?.triggerPhrase == "morning review {topic}")

            #expect(!recorder.saveReviewed(hand: DesktopHand(.program), on: mac))
            #expect(recorder.saveReviewed(hand: DesktopHand(.hardware), on: mac))
            let rawText = try String(
                contentsOf: folder.appending(path: "learned-morning-review.json"),
                encoding: .utf8
            )
            #expect(!rawText.localizedCaseInsensitiveContains("Q3 Budget") && rawText.contains("{topic}"))

            let reloaded = DesktopSkills(defaults, folder: folder)
            let run = try #require(reloaded.book.run(
                for: "morning review Roadmap",
                front: FrontPlace(name: "Finder", bundleID: "com.apple.finder")
            ))
            #expect(run.calls == [
                .openApp("Letter"), .press("Preview"), .turn("Grid", on: true),
                .type("Roadmap", field: "Search"), .type("Roadmap", field: "Title"), .scroll(down: true)
            ])
        }
    }

    @Test("Protected apps, focus timeout, typing-only Done, fold cancel, and duplicate guard")
    func focusTimeoutTypingOnlyFoldAndDuplicateGuards() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            focusField(named: "Search")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 330), on: mac)
            textFocus.state.withLock { $0.failure = .noAnswer }
            await typeHardware("secret", finishReturn: false, on: mac)
            #expect(!recorder.canFinishRecording)
            textFocus.state.withLock { $0.failure = nil }

            await typeHardware("Draft", finishReturn: false, on: mac)
            #expect(recorder.canFinishRecording)
            #expect(await recorder.finishForReview(named: "Type Only", on: mac))
            #expect(recorder.draft?.steps.count == 2)
            recorder.cancel()

            #expect(recorder.start(on: mac))
            let savedFront = front.front
            front.front = try FrontApp(
                processID: FakeJobWindows.processID,
                app: MenuApp(
                    bundleID: FrontmostAppBundleID("com.apple.notificationcenterui"),
                    name: "Notification Center"
                ),
                opensWebPages: false,
                bundle: URL(fileURLWithPath: "/System/Library/CoreServices/NotificationCenter.app")
            )
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            front.front = savedFront
            #expect(await !recorder.finishForReview(named: "Ignored", on: mac) && recorder.state == .idle)

            #expect(recorder.start(on: mac))
            mac.ask.services.panel.show(mac)
            mac.ask.services.panel.fold()
            #expect(recorder.state == .idle)
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            #expect(recorder.state == .idle)

            for attempt in 1 ... 2 {
                #expect(recorder.start(on: mac))
                await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
                #expect(await recorder.finishForReview(named: "", on: mac))
                let saved = recorder.saveReviewed(hand: DesktopHand(.hardware), on: mac)
                #expect(saved == (attempt == 1))
                if attempt == 2 {
                    #expect(recorder.saveError?.contains("already exists") == true)
                    recorder.cancel()
                }
            }
        }
    }

    @Test("Enqueue-time validation blocks protected/secure keys during delayed scans and finish drains FIFO")
    func enqueueValidationDrainOnFinishAndMultiSlotRename() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.025) } }
            let savedFront = front.front
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            front.front = try FrontApp(
                processID: FakeJobWindows.processID,
                app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.keychainaccess"), name: "Keychain Access"),
                opensWebPages: false
            )
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 0, characters: "p", hasShortcutModifiers: false),
                on: mac
            )
            front.front = savedFront
            focusField(named: "Search", subrole: "AXSecureTextField")
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 0, characters: "s", hasShortcutModifiers: false),
                on: mac
            )
            focusField(named: "Search")
            recorder.enqueueHardwareInput(.scroll(source: 0, down: true), on: mac)

            #expect(await recorder.finishForReview(named: "Drained", on: mac))
            windows.state.withLock { $0.beforeScreenPart = nil }
            let drained = try #require(recorder.draft)
            #expect(drained.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Preview"),
                .scroll(down: true)
            ])
            #expect(drained.skippedProtectedCount == 1 && drained.skippedSecureCount == 1)
            recorder.cancel()

            #expect(recorder.start(on: mac))
            focusField(named: "Search")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 330), on: mac)
            await typeHardware("alpha", on: mac)
            focusField(named: "Title")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 390), on: mac)
            await typeHardware("beta", on: mac)
            #expect(await recorder.finishForReview(named: "Pair", on: mac))
            let slots = try #require(recorder.draft?.slots)
            try #require(slots.count == 2)
            recorder.renameSlot(id: slots[0].id, to: "")
            recorder.renameSlot(id: slots[1].id, to: "")
            recorder.updateTriggerPhrase("please pair {} and {}")
            recorder.renameSlot(id: slots[1].id, to: "heading")
            recorder.renameSlot(id: slots[0].id, to: "query")
            #expect(recorder.draft?.triggerPhrase == "please pair {query} and {heading}")
            let compiled = try SkillCompiler.compile(#require(recorder.draft))
            let book = SkillBook([compiled.skill])
            let run = try #require(book.run(
                for: "please pair Budget and Q3",
                front: FrontPlace(name: "Letter", bundleID: "com.example.letter")
            ))
            #expect(run.calls == [.type("Budget", field: "Search"), .type("Q3", field: "Title")])
        }
    }
}

extension DesktopSkillRecorderTests {
    @Test("Backspace and shortcuts validate focus before enqueueing and never erase across focus loss")
    func controlKeysValidateFocusBeforeEnqueue() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))
            focusField(named: "Search")
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 330)), on: mac)
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 0, characters: "a", hasShortcutModifiers: false), on: mac
            )
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 0, characters: "b", hasShortcutModifiers: false), on: mac
            )
            await recorder.drainHardwareInput()
            #expect(recorder.typingBuffer == "ab")

            textFocus.state.withLock { $0.focused = nil }
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 51, characters: nil, hasShortcutModifiers: false), on: mac
            )
            textFocus.state.withLock { $0.failure = .noAnswer }
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 51, characters: nil, hasShortcutModifiers: false), on: mac
            )
            await recorder.drainHardwareInput()
            #expect(recorder.typingBuffer == "ab")

            focusField(named: "Search", subrole: "AXSecureTextField")
            recorder.enqueueHardwareInput(
                .keyDown(source: 0, keyCode: 51, characters: nil, hasShortcutModifiers: false), on: mac
            )
            await recorder.drainHardwareInput()
            #expect(recorder.typingBuffer.isEmpty && recorder.session.skippedSecureCount == 1)
        }
    }

    @Test("Switch confirmation skips unchanged switches and isolates restart mid-read")
    func switchSafetyAndRestartIsolation() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.02) } }
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 270)), on: mac)
            recorder.enqueueHardwareInput(.mouseUp(source: 0, point: CGPoint(x: 120, y: 270)), on: mac)
            await recorder.drainHardwareInput()
            windows.state.withLock { $0.beforeScreenPart = nil }
            #expect(recorder.state == .recording(steps: 0, skippedSensitive: 0, lastStep: nil))

            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 270), on: mac)
            windows.state.withLock { state in
                state.beforeScreenPart = { [windows] in
                    windows.edit("AXCheckBox") { $0.number = 1 }
                    Thread.sleep(forTimeInterval: 0.03)
                }
            }
            let upTask = Task {
                await recorder.recordHardwareMouseUp(source: 0, at: CGPoint(x: 120, y: 270), on: mac)
            }
            await Task.yield()
            recorder.cancel()
            #expect(recorder.start(on: mac))
            await upTask.value
            windows.state.withLock { $0.beforeScreenPart = nil }
            #expect(recorder.state == .recording(steps: 0, skippedSensitive: 0, lastStep: nil))
        }
    }

    @Test("Security boundaries, app transition checks, and app identity display hold on invalid drafts")
    func securityBoundariesAndAppTransitions() async throws {
        try await withHost { mac, _, _ in
            let desktop = mac.ask.services.desktop
            let recorder = desktop.talk.recorder
            #expect(recorder.start(on: mac))
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            power.setScreenLocked(true)
            let outcome = recorder.recordDemonstrationEvent(
                SkillDemonstrationEvent(
                    appBundleID: "com.example.letter",
                    appName: "Letter",
                    kind: .scroll(down: true),
                    isHardwareInput: true
                ),
                on: mac
            )
            #expect(outcome == .skippedProtectedApp && recorder.state == .idle)

            power.setScreenLocked(false)
            #expect(recorder.start(on: mac))
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            front.front = try FrontApp(
                processID: FakeJobWindows.processID,
                app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.mail"), name: "NotMail"),
                opensWebPages: false
            )
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 110), on: mac)
            #expect(await recorder.finishForReview(named: "Two App Flow", on: mac))
            let draft = try #require(recorder.draft)
            #expect(recorder.draftApps(for: draft).map(\.bundleID) == ["com.apple.mail", "com.example.letter"])
            #expect(!recorder.saveReviewed(hand: DesktopHand(.hardware), on: mac))

            let firstOpen = try #require(recorder.draft?.steps.first)
            recorder.removeStep(id: firstOpen.id)
            if case .failure = recorder.previewCompilation(skills: mac.ask.services.skills) {
                #expect(try recorder.draftApps(for: #require(recorder.draft)).count == 2)
            } else {
                Issue.record("Expected failure when removing leading openApp in multi-app draft")
            }
            recorder.cancel()

            #expect(recorder.start(on: mac))
            let start = ContinuousClock.now
            #expect(!desktop.handleHardwareEscape(at: start))
            #expect(desktop.handleHardwareEscape(at: start + .milliseconds(200)) && recorder.state == .idle)
        }
    }

    @Test("Shortcut-split typing preserves earlier text, delayed switch baseline works, and step deletion prunes slot")
    func incrementalChunksDelayedSwitchBaselineAndSlotCleanup() async throws {
        try await withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            focusField(named: "Search")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 330), on: mac)
            await typeHardware("Q3 ", finishReturn: false, on: mac)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 124, characters: nil, hasShortcutModifiers: true, on: mac
            )
            await typeHardware("Budget", on: mac)
            focusField(named: "Title")
            await recorder.recordHardwareMouseDown(source: 0, at: CGPoint(x: 120, y: 390), on: mac)
            await typeHardware("Q3 Budget", on: mac)
            #expect(await recorder.finishForReview(named: "Split Input", on: mac))
            let splitDraft = try #require(recorder.draft)
            #expect(splitDraft.slots.count == 1 && splitDraft.slots.first?.occurrenceCount == 2)

            for step in splitDraft.steps where step.summary.contains("{search}") {
                recorder.removeStep(id: step.id)
            }
            recorder.updateDraft { draft in
                draft.steps.append(SkillDraftStep(
                    appBundleID: "com.example.letter", appName: "Letter", action: .press(name: "Preview")
                ))
            }
            let cleaned = try #require(recorder.draft)
            #expect(cleaned.slots.isEmpty && !cleaned.triggerPhrase.contains("{search}"))
            #expect(throws: Never.self) { _ = try SkillCompiler.compile(cleaned) }
            recorder.cancel()

            #expect(recorder.start(on: mac))
            windows.edit("AXCheckBox") { $0.number = 0 }
            windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.03) } }
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 270)), on: mac)
            windows.edit("AXCheckBox") { $0.number = 1 }
            recorder.enqueueHardwareInput(.mouseUp(source: 0, point: CGPoint(x: 120, y: 270)), on: mac)
            #expect(await recorder.finishForReview(named: "Queued Toggle", on: mac))
            windows.state.withLock { $0.beforeScreenPart = nil }
            let toggleDraft = try #require(recorder.draft)
            #expect(toggleDraft.steps.map(\.action) == [
                .openApp(bundleID: "com.example.letter", appName: "Letter"),
                .press(name: "Preview"),
                .turnSwitch(name: "Grid", on: true)
            ])
        }
    }

    @Test("Enqueue-time click capture preserves demonstrated button even when UI swaps before scan")
    func enqueueClickCapturePreservesSwappedButton() async throws {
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
        }
    }
}
