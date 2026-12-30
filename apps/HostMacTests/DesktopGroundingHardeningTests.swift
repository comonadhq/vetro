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

@MainActor
@Suite("Desktop grounding, Finder selection and disambiguation hardening", .serialized, .timeLimit(.minutes(1)))
struct DesktopGroundingHardeningTests {
    private let suite = DesktopAskTests()

    private func anchor(
        at point: GroundingPoint,
        front: FrontApp,
        sessionID: UUID,
        revision: UInt64 = 1
    ) -> HostProductivityState.ClientTouchAnchor {
        .init(
            point: point,
            kind: .handle,
            sessionID: sessionID,
            surfaceRevision: revision,
            ownerProcessID: front.processID,
            bundleID: front.app.bundleID.value,
            capturedAt: .now
        )
    }

    @Test("Already-set and unknown-state switches never toggle via local or remote grounding")
    func switchStateGuardsOnPointedAndRemoteGrounding() async throws {
        let mac = try suite.makeFreeMac()
        mac.ask.services.preferences.pointing = true
        suite.windows.show([
            .window("Main", [
                FakePart(
                    role: "AXCheckBox", title: "Grid", number: 1, frame: CGRect(x: 100, y: 100, width: 90, height: 30)
                ),
                FakePart(
                    role: "AXCheckBox", title: "Sync", number: nil, frame: CGRect(x: 300, y: 100, width: 90, height: 30)
                )
            ])
        ])
        let front = try #require(mac.frontmostAppObserver.frontApp())
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        desktop.freezeGroundingIfNeeded(for: "turn on this", on: mac)
        try await suite.waitUntil { desktop.talk.grounding?.controlName == "Grid" }
        await desktop.take(utterance: "turn on this", on: mac)
        #expect(desktop.phase == .ended(.alreadySet) && suite.windows.pressed.isEmpty)

        desktop.reset()
        desktop.talk.pointerProvider = { (GroundingPoint(x: 320, y: 110), .now) }
        desktop.freezeGroundingIfNeeded(for: "turn on this", on: mac)
        try await suite.waitUntil { desktop.talk.grounding?.controlName == "Sync" }
        await desktop.take(utterance: "turn on this", on: mac)
        guard case let .show(shownControl, _) = desktop.phase else {
            Issue.record("Expected show/finger for unknown-state switch, got \(desktop.phase)")
            return
        }
        #expect(shownControl.name == "Sync" && suite.windows.pressed.isEmpty)

        guard case let .read(look) = await mac.accessibilityReader.readScreen(front) else {
            Issue.record("Expected screen read")
            return
        }
        let sessionID = UUID()
        mac.productivity.clientTouchAnchor = anchor(
            at: GroundingPoint(x: 120, y: 110),
            front: front,
            sessionID: sessionID
        )
        let remoteAlreadyOn = mac.groundedClientFinding(
            for: "turn on this", in: look, front: front, sessionID: sessionID, surfaceRevision: 1
        )
        if case let .alreadySet(ctrl) = remoteAlreadyOn { #expect(ctrl.name == "Grid") } else {
            Issue.record("Expected alreadySet for remote on switch, got \(String(describing: remoteAlreadyOn))")
        }

        mac.productivity.clientTouchAnchor = anchor(
            at: GroundingPoint(x: 320, y: 110),
            front: front,
            sessionID: sessionID
        )
        let remoteUnknown = mac.groundedClientFinding(
            for: "turn on this", in: look, front: front, sessionID: sessionID, surfaceRevision: 1
        )
        if case let .finger(ctrl, _) = remoteUnknown { #expect(ctrl.name == "Sync") } else {
            Issue.record("Expected finger for remote unknown switch, got \(String(describing: remoteUnknown))")
        }
    }

    @Test("Frozen grounding refuses same-title different window, new sheet and replaced control")
    func frozenGroundingVerifiesWindowSheetAndControlIdentity() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([
            .window("Same Title", [.button("Preview").placed(x: 100, y: 100)]),
            .window("Same Title", [.button("Delete").placed(x: 500, y: 500)])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }

        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        let secondWindow = suite.windows.state.withLock { $0.windows[1] }
        suite.windows.state.withLock { $0.focused = secondWindow }
        await desktop.take(utterance: "click this", on: mac)
        #expect(desktop.phase == .ended(.changed))

        desktop.reset()
        suite.windows.state.withLock { $0.focused = nil }
        suite.windows.show([.window("Doc", [.button("Preview").placed(x: 100, y: 100)])])
        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        suite.windows.show([
            .window("Doc", [
                .button("Preview").placed(x: 100, y: 100),
                .sheet([.button("Details").placed(x: 100, y: 100)])
            ])
        ])
        await desktop.take(utterance: "click this", on: mac)
        #expect(desktop.phase == .ended(.changed))
    }

    @Test("Finder selection cue freezes selected files and previews them for hand-approved filing")
    func finderSelectionFreezeAndFilingPreview() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "vetro-sel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileA = tempDir.appending(path: "Invoice-A.pdf")
        let fileB = tempDir.appending(path: "Invoice-B.pdf")
        try Data("a".utf8).write(to: fileA)
        try Data("b".utf8).write(to: fileB)

        let mac = try suite.makeMac()
        mac.turnAsk(true)
        suite.front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.finder"), name: "Finder"),
            opensWebPages: false
        )
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in .files([fileA, fileB]) }

        desktop.freezeGroundingIfNeeded(for: "move these files into folder Archive", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        #expect(desktop.talk.grounding?.source == .finderSelection)
        #expect(desktop.talk.grounding?.subtitle == "“these” → 2 selected files in Finder")

        await desktop.take(utterance: "move these files into folder Archive", on: mac)
        #expect(desktop.phase == .files)
        guard case let .preview(plan) = desktop.filing?.stage else {
            let stage = String(describing: desktop.filing?.stage)
            Issue.record("Expected filing preview for frozen Finder selection, got \(stage)")
            return
        }
        #expect(plan.items.map(\.name) == ["Invoice-A.pdf", "Invoice-B.pdf"])
        #expect(plan.request.folder == "Archive")
    }

    @Test("Incomplete search and identical filenames preserve choices for folder or numbered selection")
    func incompleteFileSearchAndFolderDisambiguation() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        let docsBudget = NamedTargetCandidate(
            id: "/Users/test/Documents/Budget.pdf",
            title: "Budget.pdf",
            subtitle: "Documents",
            path: "/Users/test/Documents/Budget.pdf",
            kind: .finderItem
        )
        let dlBudget = NamedTargetCandidate(
            id: "/Users/test/Downloads/Budget.pdf",
            title: "Budget.pdf",
            subtitle: "Downloads",
            path: "/Users/test/Downloads/Budget.pdf",
            kind: .spotlightFile
        )
        desktop.talk.fileSearch = HostFileSearchPort { _ in
            HostFileSearchPort.SearchResult(candidates: [docsBudget], isComplete: false)
        }
        await desktop.take(utterance: "find file Budget.pdf", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        #expect(desktop.talk.pendingFileChoices == [docsBudget])

        desktop.reset()
        desktop.talk.fileSearch = HostFileSearchPort { _ in
            HostFileSearchPort.SearchResult(candidates: [docsBudget, dlBudget], isComplete: true)
        }
        await desktop.take(utterance: "find file Budget.pdf", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        #expect(desktop.talk.pendingFileChoices == [docsBudget, dlBudget])

        await desktop.take(utterance: "in Downloads", on: mac)
        #expect(desktop.phase == .ended(.done))
        #expect(desktop.talk.notice?.text.contains("Downloads") == true)
        #expect(desktop.talk.pendingFileChoices.isEmpty)

        await desktop.take(utterance: "find file Budget.pdf", on: mac)
        #expect(desktop.talk.pendingFileChoices == [docsBudget, dlBudget])
        await desktop.take(utterance: "the first one", on: mac)
        #expect(desktop.phase == .ended(.done))
        #expect(desktop.talk.notice?.text.contains("Documents") == true)
    }

    @Test("Draft dictation modes invoke live grounding freeze and subtitle")
    func draftDictationFreezesGroundingOnPartialCue() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        mac.ask.services.preferences.previewSpeech = true
        suite.windows.show([
            .window("Draft", [
                .button("Preview").placed(x: 100, y: 100),
                .button("Details").placed(x: 320, y: 100)
            ])
        ])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        var pointer = GroundingPoint(x: 120, y: 110)
        desktop.talk.pointerProvider = { (pointer, .now) }

        let backend = FakeDictationBackend()
        desktop.dictate(on: mac, using: backend)
        try await suite.waitUntil { desktop.draft.phase == .listening }
        let session = try #require(backend.latestSession)

        session.emit(.volatile("click this"))
        try await suite.waitUntil { desktop.talk.grounding?.controlName == "Preview" }
        #expect(desktop.talk.grounding?.subtitle == "“this” → Preview in Letter")

        pointer = GroundingPoint(x: 340, y: 110)
        session.emit(.finalized("click this"))
        await desktop.draft.stop()
        try await suite.waitUntil { desktop.phase != .idle && desktop.phase != .looking }
        guard case let .review(control, .press, .exactName) = desktop.phase else {
            Issue.record("Expected Preview review from draft dictation, got \(desktop.phase)")
            return
        }
        #expect(control.name == "Preview")
    }

    @Test("Second touch question or new click clears prior Client touch anchor immediately")
    func secondTouchClearsPriorClientTouchAnchor() async throws {
        let mac = try suite.makeMac()
        let front = try #require(mac.frontmostAppObserver.frontApp())
        let sessionID = UUID()
        mac.productivity.clientTouchAnchor = .init(
            point: GroundingPoint(x: 120, y: 110),
            kind: .handle,
            sessionID: sessionID,
            surfaceRevision: 3,
            ownerProcessID: front.processID,
            bundleID: front.app.bundleID.value,
            capturedAt: .now
        )
        let arbiter = HostSessionArbiter(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore()
        )
        let question = try PointQuestion(number: 2, surfaceRevision: 3, normalizedX: 0.5, normalizedY: 0.5)
        let handled = await mac.handleTouchControlMessage(
            .touch(.kindQuestion(question)), sessionID: sessionID, on: arbiter
        )
        #expect(handled)
        #expect(mac.productivity.clientTouchAnchor == nil)
    }
}

extension DesktopGroundingHardeningTests {
    @Test("Reused AX element with changed title and Finder window switch both refuse focus drift")
    func reusedElementRenameAndFinderWindowSwitchRefused() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([.window("Doc", [.button("Preview").placed(x: 100, y: 100)])])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }

        desktop.freezeGroundingIfNeeded(for: "click this", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        suite.windows.edit("AXButton") { $0.title = "Details" }
        await desktop.take(utterance: "click this", on: mac)
        #expect(desktop.phase == .ended(.changed))

        desktop.reset()
        suite.front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.finder"), name: "Finder"),
            opensWebPages: false
        )
        suite.windows.show([
            .window("Folder A", [.button("Preview").placed(x: 100, y: 100)]),
            .window("Folder B", [.button("Details").placed(x: 500, y: 500)])
        ])
        let file = FileManager.default.temporaryDirectory.appending(path: "vetro-drift-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in .files([file]) }

        desktop.freezeGroundingIfNeeded(for: "please move these files into folder \"Archive\"", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        suite.windows.focus { $0.title == "Folder B" }
        await desktop.take(utterance: "please move these files into folder \"Archive\"", on: mac)
        #expect(desktop.phase == .ended(.nothingFound))

        desktop.reset()
        suite.windows.focus { $0.title == "Folder A" }
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in .tooMany }
        await desktop.take(utterance: "move these files into folder Archive", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        #expect(desktop.talk.notice == .missed(FilingProblem.tooMany.message))
    }

    @Test("Quoted filename, explicit location mismatch and >5 candidate folder ties stay safe")
    func filingQuotesLocationAndSixCandidateFolderTies() async throws {
        let quoted = try #require(FilingRequest("move \"these\" into folder Archive"))
        #expect(quoted.operation == .gather("these"))

        let tempDir = FileManager.default.temporaryDirectory.appending(path: "vetro-loc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let file = tempDir.appending(path: "Note.txt")
        try Data("x".utf8).write(to: file)
        let mismatch = try #require(FilingRequest("move these files into folder Archive in Documents"))
        #expect(mismatch.isSelectedFiles && mismatch.location == .documents)
        await #expect(throws: FilingProblem.changed) {
            _ = try await FilingPlan.inspectSelected(mismatch, urls: [file])
        }

        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let six = (1 ... 6).map { index in
            NamedTargetCandidate(
                id: "/Users/test/\(index == 2 || index == 6 ? "Archive" : "Dir\(index)")/Budget.pdf",
                title: "Budget.pdf",
                subtitle: index == 2 || index == 6 ? "Archive" : "Dir\(index)",
                path: "/Users/test/\(index == 2 || index == 6 ? "Archive" : "Dir\(index)")/Budget.pdf",
                kind: .spotlightFile
            )
        }
        desktop.talk.fileSearch = HostFileSearchPort { _ in
            HostFileSearchPort.SearchResult(candidates: six, isComplete: true)
        }
        await desktop.take(utterance: "find file Budget.pdf", on: mac)
        #expect(desktop.talk.pendingFileChoices.count == 6)
        await desktop.take(utterance: "in Archive", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        #expect(desktop.talk.pendingFileChoices.count == 2)
    }

    @Test("Incomplete single file candidate cannot become unique by repeating its filename")
    func incompleteSingleCandidateRequiresExplicitNumberConfirmation() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let only = NamedTargetCandidate(
            id: "/Users/test/Documents/Budget.pdf",
            title: "Budget.pdf",
            subtitle: "Documents",
            path: "/Users/test/Documents/Budget.pdf",
            kind: .finderItem
        )
        desktop.talk.fileSearch = HostFileSearchPort { _ in
            HostFileSearchPort.SearchResult(candidates: [only], isComplete: false)
        }
        await desktop.take(utterance: "find file Budget.pdf", on: mac)
        #expect(desktop.phase == .ended(.unclear))
        await desktop.take(utterance: "Budget.pdf", on: mac)
        #expect(desktop.phase == .ended(.unclear) && desktop.talk.pendingFileChoices == [only])
        await desktop.take(utterance: "choose one", on: mac)
        #expect(desktop.phase == .ended(.done))
    }

    @Test("Finder selection captures before screen scan and resolves singular move-this after noun arrives")
    func finderSelectionCapturesBeforeScanAndResolvesSingularCue() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "vetro-sing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let first = tempDir.appending(path: "Alpha.pdf")
        let second = tempDir.appending(path: "Beta.pdf")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.finder"), name: "Finder"),
            opensWebPages: false
        )
        suite.windows.show([.window("Work", [.button("Preview").placed(x: 100, y: 100)])])
        let desktop = mac.ask.services.desktop
        defer {
            suite.windows.state.withLock { $0.beforeScreenPart = nil }
            desktop.reset()
        }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        let liveSelection = Mutex<[URL]>([first])
        suite.windows.state.withLock { state in
            state.beforeScreenPart = {
                liveSelection.withLock { $0 = [second] }
            }
        }
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in
            .files(liveSelection.withLock { $0 })
        }

        desktop.freezeGroundingIfNeeded(for: "move this", on: mac)
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        desktop.freezeGroundingIfNeeded(for: "move this file", on: mac)
        #expect(desktop.talk.grounding?.source == .finderSelection)

        await desktop.take(utterance: "move this file into folder Archive", on: mac)
        #expect(desktop.phase == .files)
        guard case let .preview(plan) = desktop.filing?.stage else {
            Issue.record("Expected preview for Alpha.pdf, got \(String(describing: desktop.filing?.stage))")
            return
        }
        #expect(plan.items.map(\.name) == ["Alpha.pdf"])
    }

    @Test("Show Me mode admits multi-step guide requests and expired grounding refuses instead of recapturing")
    func showModeMultiStepGuideAndExpiredGroundingRefusal() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.mode = .show
        desktop.words = "Show me how to click Format then click Bold"
        #expect(desktop.canStart)
        desktop.words = "Format; Bold"
        #expect(!desktop.canStart)
        desktop.mode = .review
        suite.front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.finder"), name: "Finder"),
            opensWebPages: false
        )
        let tempFile = FileManager.default.temporaryDirectory.appending(path: "vetro-exp-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }
        desktop.talk.finderSelection = HostFinderSelectionPort { _, _ in .files([tempFile]) }
        let makeSnap: (String, ContinuousClock.Instant) -> GroundingSnapshot = { title, at in
            GroundingSnapshot(
                cue: .theseItems,
                appName: "Finder",
                bundleID: "com.apple.finder",
                windowTitle: title,
                point: nil,
                selectionSummary: "1 file",
                source: .finderSelection,
                capturedAt: at
            )
        }
        let expiredSnapshot = makeSnap("Work", .now - .seconds(10))
        desktop.talk.frozenTarget = DesktopTalk.FrozenTarget(
            snapshot: expiredSnapshot, finderSelection: [tempFile], hasFinderSelection: true, isResolved: true
        )
        await desktop.take(utterance: "move these files into folder Archive", on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        let newerAt = ContinuousClock.now
        let (started, markStarted) = AsyncStream<Void>.makeStream()
        let (release, markRelease) = AsyncStream<Void>.makeStream()
        desktop.talk.frozenTarget = DesktopTalk.FrozenTarget(snapshot: expiredSnapshot, hasFinderSelection: true)
        desktop.talk.groundingTask = Task { for await _ in release {} }
        let front = try #require(suite.front.front)
        let pending = Task { @MainActor in
            markStarted.finish()
            return await desktop.takeFrozenFinderSelection(for: front, on: mac)
        }
        for await _ in started {}
        desktop.talk.frozenTarget = DesktopTalk.FrozenTarget(
            snapshot: makeSnap("New", newerAt), hasFinderSelection: true, isResolved: true
        )
        markRelease.finish()
        _ = await pending.value
        #expect(desktop.talk.frozenTarget?.snapshot.capturedAt == newerAt)
    }
}
