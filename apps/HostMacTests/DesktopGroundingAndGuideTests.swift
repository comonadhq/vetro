import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Desktop live grounding, named targets and interactive guides", .serialized, .timeLimit(.minutes(1)))
struct DesktopGroundingAndGuideTests {
    private let suite = DesktopAskTests()

    private func touchAnchor(
        at point: GroundingPoint,
        ownerPID: Int32,
        bundleID: String,
        sessionID: UUID,
        revision: UInt64 = 7,
        capturedAt: ContinuousClock.Instant = .now
    ) -> HostProductivityState.ClientTouchAnchor {
        .init(
            point: point,
            kind: .handle,
            sessionID: sessionID,
            surfaceRevision: revision,
            ownerProcessID: ownerPID,
            bundleID: bundleID,
            capturedAt: capturedAt
        )
    }

    @Test("Live deictic freeze locks control at partial speech and refuses window drift [prop:voice-live-grounding]")
    func liveDeicticFreezeAndDriftRefusal() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        let previewFrame = CGRect(x: 100, y: 100, width: 90, height: 30)
        let otherFrame = CGRect(x: 320, y: 100, width: 90, height: 30)
        suite.windows.show([
            .window("First", [
                .button("Preview").placed(x: 100, y: 100),
                .button("Other").placed(x: 320, y: 100)
            ]),
            .window("Second", [.button("Preview").placed(x: 500, y: 500)])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        var pointer = GroundingPoint(x: previewFrame.midX, y: previewFrame.midY)
        desktop.talk.pointerProvider = { (pointer, .now) }

        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let session = try #require(backend.latestSession)

        session.emit(.volatile("click this"))
        try await suite.waitUntil { desktop.talk.grounding?.controlName == "Preview" }
        #expect(desktop.talk.grounding?.subtitle.contains("Preview") == true)

        pointer = GroundingPoint(x: otherFrame.midX, y: otherFrame.midY)
        session.emit(.finalized("click this"))
        try await suite.waitUntil { desktop.phase != .idle && desktop.phase != .looking }
        guard case let .review(control, .press, .exactName) = desktop.phase else {
            Issue.record("Expected Preview review after finalized click this, got \(desktop.phase)")
            return
        }
        #expect(control.name == "Preview")
        #expect(desktop.talk.grounding == nil)

        desktop.reset()
        pointer = GroundingPoint(x: previewFrame.midX, y: previewFrame.midY)
        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        try await suite.waitUntil { desktop.talk.grounding?.windowTitle == "First" }
        suite.windows.focus { $0.title == "Second" }
        await desktop.take(utterance: "click this", on: mac)
        #expect(desktop.phase == .ended(.changed))

        suite.windows.state.withLock { $0.focused = nil }
        mac.ask.services.preferences.blocked["com.example.letter"] = "Letter"
        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        #expect(desktop.talk.grounding == nil)
    }

    @Test("Self-correction drops stale deictic freeze before resolving corrected target")
    func selfCorrectionDropsStaleFreeze() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([
            .window("First", [
                .button("Preview").placed(x: 100, y: 100),
                .button("Details").placed(x: 320, y: 100)
            ])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        try await suite.waitUntil { desktop.talk.grounding != nil }

        await desktop.take(utterance: "click this actually click Details", on: mac)
        guard case let .review(control, .press, .exactName) = desktop.phase else {
            Issue.record("Expected Details review, got \(desktop.phase)")
            return
        }
        #expect(control.name == "Details")
        #expect(desktop.talk.grounding == nil)
    }

    @Test("Unified Client touch anchor grounds local and remote deictic asks with zero extra wire data")
    func clientTouchAnchorUnification() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([
            .window("Main", [
                .button("Preview").placed(x: 100, y: 100),
                .button("Details").placed(x: 320, y: 100),
                FakePart(
                    role: "AXCheckBox",
                    title: "Dark Mode",
                    number: 0,
                    frame: CGRect(x: 100, y: 200, width: 90, height: 30)
                )
            ])
        ])
        let front = try #require(mac.frontmostAppObserver.frontApp())
        let sessionID = UUID()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now - .seconds(10)) }
        mac.productivity.clientTouchAnchor = touchAnchor(
            at: GroundingPoint(x: 340, y: 110),
            ownerPID: front.processID,
            bundleID: front.app.bundleID.value,
            sessionID: sessionID,
            revision: 1
        )
        await desktop.take(utterance: "click this", on: mac)
        guard case let .review(control, .press, .exactName) = desktop.phase else {
            Issue.record("Expected Details review from Client touch anchor, got \(desktop.phase)")
            return
        }
        #expect(control.name == "Details")
        #expect(mac.productivity.clientTouchAnchor == nil)
    }
}

extension DesktopGroundingAndGuideTests {
    @Test("Remote Client touch anchor grounds active session asks and rejects expired or foreign touches")
    func clientTouchAnchorGroundsRemoteAsk() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        suite.windows.show([
            .window("Main", [
                .button("Details").placed(x: 320, y: 100),
                FakePart(
                    role: "AXCheckBox",
                    title: "Dark Mode",
                    number: 0,
                    frame: CGRect(x: 100, y: 200, width: 90, height: 30)
                )
            ])
        ])
        let front = try #require(mac.frontmostAppObserver.frontApp())
        let bundle = front.app.bundleID.value
        let sessionID = UUID()
        guard case let .read(look) = await mac.accessibilityReader.readScreen(front) else {
            Issue.record("Expected screen read")
            return
        }
        mac.productivity.clientTouchAnchor = touchAnchor(
            at: GroundingPoint(x: 120, y: 210), ownerPID: front.processID, bundleID: bundle, sessionID: sessionID
        )
        let finding = mac.groundedClientFinding(
            for: "turn on this", in: look, front: front, sessionID: sessionID, surfaceRevision: 7
        )
        guard case let .step(switchControl, .turnOn, .exactName) = finding else {
            Issue.record("Expected switch turnOn finding, got \(String(describing: finding))")
            return
        }
        #expect(switchControl.name == "Dark Mode" && mac.productivity.clientTouchAnchor == nil)

        mac.productivity.clientTouchAnchor = touchAnchor(
            at: GroundingPoint(x: 340, y: 110), ownerPID: front.processID + 99, bundleID: bundle, sessionID: sessionID
        )
        #expect(mac.groundedClientFinding(
            for: "click this", in: look, front: front, sessionID: sessionID, surfaceRevision: 7
        ) == .unclear)

        mac.productivity.clientTouchAnchor = touchAnchor(
            at: GroundingPoint(x: 340, y: 110),
            ownerPID: front.processID,
            bundleID: bundle,
            sessionID: sessionID,
            capturedAt: .now - .seconds(6)
        )
        #expect(mac.groundedClientFinding(
            for: "click this", in: look, front: front, sessionID: sessionID, surfaceRevision: 7
        ) == .unclear)

        mac.productivity.clientTouchAnchor = touchAnchor(
            at: GroundingPoint(x: 340, y: 110), ownerPID: front.processID, bundleID: bundle, sessionID: sessionID
        )
        #expect(mac.groundedClientFinding(
            for: "click this", in: look, front: front, sessionID: sessionID, surfaceRevision: 8
        ) == .unclear)
    }

    @Test("Named window and file lookups resolve unique hits and ask instead of guessing ties")
    func namedWindowAndFileDisambiguation() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        suite.windows.show([
            .window("Main", [.button("Preview").placed(x: 100, y: 100)]),
            .window("Report Q1", [.button("A").placed(x: 100, y: 100)]),
            .window("Report Q2", [.button("B").placed(x: 100, y: 100)])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "focus window Report", on: mac)
        guard case let .windows(tied) = desktop.phase else {
            Issue.record("Expected disambiguation window list, got \(desktop.phase)")
            return
        }
        #expect(tied.map(\.title) == ["Report Q1", "Report Q2"])

        desktop.reset()
        await desktop.take(utterance: "focus window Report Q2", on: mac)
        guard case let .focus(picked) = desktop.phase else {
            Issue.record("Expected unique window focus, got \(desktop.phase)")
            return
        }
        #expect(picked.title == "Report Q2")

        desktop.reset()
        let fileCandidates = [
            ("Documents", "Budget-2026.pdf", "/Users/test/Documents/Budget-2026.pdf"),
            ("Downloads", "Budget-2027.pdf", "/Users/test/Downloads/Budget-2027.pdf"),
            (".ssh", "Budget_key", "/Users/test/.ssh/Budget_key")
        ].map { NamedTargetCandidate(id: $2, title: $1, subtitle: $0, path: $2, kind: .spotlightFile) }
        desktop.talk.fileSearch = HostFileSearchPort { _ in .init(candidates: fileCandidates, isComplete: true) }
        await desktop.take(utterance: "find file Budget", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        #expect(desktop.talk.notice?.text.contains("Budget-2026.pdf") == true)
        #expect(desktop.talk.notice?.text.contains("Budget_key") == false)

        desktop.reset()
        await desktop.take(utterance: "find file Budget-2026.pdf", on: mac)
        #expect(desktop.phase == .ended(.done))
        #expect(desktop.talk.notice?.text.contains("Budget-2026.pdf") == true)
    }

    @Test("Interactive guide advances only on hardware clicks inside target frame [prop:voice-guide-hardware]")
    func interactiveGuideAdvancesOnHardwareClickOnly() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let formatPoint = CGPoint(x: 110, y: 110)
        let boldPoint = CGPoint(x: 260, y: 110)
        suite.windows.show([
            .window("Editor", [
                .button("Format").placed(x: 100, y: 100),
                .button("Bold").placed(x: 250, y: 100)
            ])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Show me how to click Format then click Bold", on: mac)
        #expect(desktop.mode == .review)
        #expect(desktop.currentMode == .show)
        #expect(desktop.isGuidingInteractiveStep)
        #expect(desktop.highlightLabel == "Step 1 of 2")
        guard case let .show(firstControl, _) = desktop.phase else {
            Issue.record("Expected show phase for step 1, got \(desktop.phase)")
            return
        }
        #expect(firstControl.name == "Format")

        desktop.handleGuideHardwareClick(source: 42, at: formatPoint, isMouseUp: false, on: mac)
        desktop.handleGuideHardwareClick(source: 42, at: formatPoint, isMouseUp: true, on: mac)
        try await Task.sleep(for: .milliseconds(80))
        #expect(desktop.number == 1 && desktop.isGuidingInteractiveStep)

        desktop.handleGuideHardwareClick(source: 0, at: CGPoint(x: 97, y: 110), isMouseUp: false, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: formatPoint, isMouseUp: true, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: formatPoint, isMouseUp: false, on: mac)
        #expect(desktop.number == 1 && desktop.isGuidingInteractiveStep)
        desktop.handleGuideHardwareClick(source: 0, at: CGPoint(x: 500, y: 500), isMouseUp: true, on: mac)
        try await Task.sleep(for: .milliseconds(80))
        #expect(desktop.number == 1 && desktop.isGuidingInteractiveStep)

        desktop.handleGuideHardwareClick(source: 0, at: formatPoint, isMouseUp: false, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: formatPoint, isMouseUp: true, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: formatPoint, isMouseUp: true, on: mac)
        try await suite.waitUntil {
            guard case let .show(control, _) = desktop.phase else { return false }
            return control.name == "Bold" && desktop.number == 2
        }
        #expect(desktop.highlightLabel == "Step 2 of 2")

        desktop.handleGuideHardwareClick(source: 0, at: boldPoint, isMouseUp: false, on: mac)
        #expect(desktop.isGuidingInteractiveStep)
        desktop.handleGuideHardwareClick(source: 0, at: boldPoint, isMouseUp: true, on: mac)
        #expect(desktop.phase == .ended(.done))
        #expect(desktop.talk.notice == .missed("Guide complete."))
        #expect(!desktop.isGuidingInteractiveStep)
        #expect(suite.windows.pressed.isEmpty)
    }

    @Test("Guide mode highlights pointed scroll targets instead of entering stuck scroll review")
    func guideModePointedScrollHighlightsTarget() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([
            .window("List", [.button("Feed").placed(x: 100, y: 100)])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        desktop.freezeGroundingIfNeeded(for: "Show me how to scroll down here", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }

        await desktop.take(utterance: "Show me how to scroll down here", on: mac)
        guard case let .show(control, .exactName) = desktop.phase else {
            Issue.record("Expected show phase for guide scroll here, got \(desktop.phase)")
            return
        }
        #expect(control.name == "Feed" && desktop.currentMode == .show && !desktop.awaitsApproval)
        #expect(!desktop.isGuidingInteractiveStep && !desktop.canContinueGuideStep)

        desktop.reset()
        suite.windows.show([.window("List", [.button("Feed").placed(x: 100, y: 100)])])
        desktop.freezeGroundingIfNeeded(for: "Show me how to scroll down here then click Save", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        await desktop.take(utterance: "Show me how to scroll down here then click Save", on: mac)
        #expect(desktop.currentMode == .show && !desktop.isGuidingInteractiveStep && desktop.canContinueGuideStep)

        let feedPoint = CGPoint(x: 120, y: 110)
        desktop.handleGuideHardwareClick(source: 0, at: feedPoint, isMouseUp: false, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: feedPoint, isMouseUp: true, on: mac)
        try await Task.sleep(for: .milliseconds(60))
        #expect(desktop.number == 1 && desktop.canContinueGuideStep)

        suite.windows.show([
            .window("List", [.button("Feed").placed(x: 100, y: 100), .button("Save").placed(x: 260, y: 100)])
        ])
        await desktop.next(on: mac)
        guard case let .show(saveControl, _) = desktop.phase else {
            Issue.record("Expected Save highlight on step 2 after manual scroll continuation, got \(desktop.phase)")
            return
        }
        #expect(saveControl.name == "Save" && desktop.number == 2 && desktop.isGuidingInteractiveStep)
    }

    @Test("Local file scan preserves token matches like budget 2026 for Budget-2026.pdf")
    func localFileScanPreservesTokenMatches() throws {
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "vetro-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let target = tempDir.appending(path: "Budget-2026.pdf")
        try Data("ok".utf8).write(to: target)

        let scan = HostFileSearchPort.scanDirectories([tempDir], needle: "budget 2026")
        #expect(scan.isComplete)
        #expect(scan.candidates.map(\.title) == ["Budget-2026.pdf"])
        let resolved = NamedTargetResolver.resolve(
            query: "budget 2026", candidates: scan.candidates, isComplete: scan.isComplete
        )
        if case let .unique(picked) = resolved {
            #expect(picked.title == "Budget-2026.pdf")
        } else {
            Issue.record("Expected unique resolution for Budget-2026.pdf, got \(resolved)")
        }
    }

    @Test("Typing guide steps do not auto-advance on field clicks")
    func typingGuideManualContinue() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let fieldPoint = CGPoint(x: 120, y: 110)
        suite.windows.show([
            .window("Editor", [
                FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 100, width: 120, height: 24)),
                .button("Go").placed(x: 260, y: 100)
            ])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Show me how to type \"hello\" into Search then click Go", on: mac)
        #expect(desktop.currentMode == .show && !desktop.isGuidingInteractiveStep && desktop.canContinueGuideStep)
        desktop.handleGuideHardwareClick(source: 0, at: fieldPoint, isMouseUp: false, on: mac)
        desktop.handleGuideHardwareClick(source: 0, at: fieldPoint, isMouseUp: true, on: mac)
        try await Task.sleep(for: .milliseconds(60))
        #expect(desktop.number == 1 && desktop.canContinueGuideStep)

        await desktop.next(on: mac)
        guard case let .show(second, _) = desktop.phase else {
            Issue.record("Expected Go highlight on step 2, got \(desktop.phase)")
            return
        }
        #expect(second.name == "Go" && desktop.currentMode == .show && desktop.isGuidingInteractiveStep)

        desktop.reset()
        suite.windows.show([
            .window("Editor", [
                .sheet([
                    FakePart(role: "AXTextField", title: "Name", frame: CGRect(x: 100, y: 100, width: 120, height: 24)),
                    .button("Save").placed(x: 260, y: 100)
                ])
            ])
        ])
        await desktop.take(utterance: "Show me how to add text to Name then click Save", on: mac)
        #expect(desktop.currentMode == .show && !desktop.isGuidingInteractiveStep && desktop.canContinueGuideStep)
        await desktop.next(on: mac)
        guard case let .show(sheetSave, _) = desktop.phase else {
            Issue.record("Expected Save highlight inside sheet, got \(desktop.phase)")
            return
        }
        #expect(sheetSave.name == "Save" && desktop.currentMode == .show)
    }

    @Test("Cancelled Finder selection never clobbers state")
    func cancelledFinderSelectionNeverClobbersState() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        suite.front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.finder"), name: "Finder"),
            opensWebPages: false
        )
        let (entered, markEntered) = AsyncStream<Void>.makeStream()
        let (release, markRelease) = AsyncStream<Void>.makeStream()
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in
            markEntered.finish()
            for await _ in release {}
            return .files([])
        }
        let filingTask = Task { await desktop.take(utterance: "move these files into folder Archive", on: mac) }
        for await _ in entered {}
        desktop.cancel(.stopped)
        markRelease.finish()
        await filingTask.value
        #expect(desktop.phase == .ended(.stopped) && desktop.talk.notice == nil)
    }

    @Test("Host action invalidates cached screen reads immediately")
    func hostActionInvalidatesScreenCache() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        suite.windows.show([
            .window("Main", [.button("Preview").placed(x: 100, y: 100)])
        ])
        let front = try #require(mac.frontmostAppObserver.frontApp())
        guard case let .read(first) = await mac.accessibilityReader.readScreenCached(front) else {
            Issue.record("Expected initial cached read")
            return
        }
        #expect(first.locatedControls.map(\.name) == ["Preview"])

        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "click Preview", on: mac)
        #expect(desktop.awaitsApproval)

        suite.windows.show([
            .window("Main", [.button("Done").placed(x: 100, y: 100)])
        ])
        await desktop.approve(on: mac)
        guard case let .read(after) = await mac.accessibilityReader.readScreenCached(front) else {
            Issue.record("Expected fresh read after approval")
            return
        }
        #expect(after.locatedControls.map(\.name) == ["Done"])

        desktop.reset()
        suite.windows.show((1 ... 8).map { idx in
            FakePart.window(idx == 1 ? "Main" : "Untitled", [.button("B\(idx)").placed(x: 100, y: 100)])
        })
        await desktop.take(utterance: "focus window Untitled", on: mac)
        if case let .windows(matches) = desktop.phase { #expect(matches.count == 7) } else {
            Issue.record("Expected 7 untitled windows, got \(desktop.phase)")
        }
    }
}
