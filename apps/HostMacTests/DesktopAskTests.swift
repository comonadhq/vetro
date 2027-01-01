import AppKit
import AskEngine
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Ask directly on the Mac", .serialized, .timeLimit(.minutes(1)))
struct DesktopAskTests {
    let windows = FakeJobWindows([.window("Letter", [
        .button("Preview").placed(x: 100, y: 100),
        .button("Send").placed(x: 100, y: 180),
        FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
    ])])
    let power = UnlockTestPowerPort(initialLocked: false)
    let front = FakeFrontmostAppObserver()

    func makeMac(
        model: (any AskModel)? = nil,
        askDefaults: UserDefaults? = nil,
        vision: DesktopVision? = nil,
        menus: FakeMenus? = nil,
        windowServices: HostWindowServices = HostWindowServices(),
        labels: DesktopButtonLabels = .unavailable,
        screenGranted: Bool = true,
        access: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true),
        applications: DesktopApplications = .init(
            running: { [] }, activate: { _, _ in false }, isFrontmost: { _ in true }
        )
    ) throws -> HostSessionController {
        front.front = try FrontApp(
            processID: menus == nil ? FakeJobWindows.processID : FakeMenus.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        return HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: access,
            screenRecordingChecker: StubScreenRecordingChecker(granted: screenGranted),
            tailnetSettings: .inMemory(),
            productivityServices: HostProductivityServices(
                frontmostAppObserver: front,
                accessibilityPort: (menus as (any AccessibilityPort)?) ?? windows,
                windows: windowServices
            ),
            powerServices: HostPowerServices(powerControlPort: power),
            askServices: HostAskServices(
                settings: HostAskSettings(),
                model: model,
                defaults: askDefaults,
                vision: vision,
                applications: applications,
                labels: labels
            )
        )
    }

    @Test("Show Me and Explore stay read-only even for a control that Ask can press")
    func localGuidance() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.mode = .show
        desktop.words = "Preview then Search"
        #expect(!desktop.canStart)
        desktop.words = "Preview"
        await desktop.find(on: mac)
        guard case .show = desktop.phase else { Issue.record("Expected a highlight")
            return
        }
        await desktop.approve(on: mac)
        desktop.reset()
        desktop.mode = .explore
        await desktop.find(on: mac)
        guard case let .choose(items, _) = desktop.phase else { Issue.record("Expected a control list")
            return
        }
        let summary = try #require(desktop.overview)
        #expect(summary.counts[.field] == 1)
        #expect(summary.counts[.button] == 2)
        #expect(!summary.isQuestion && !summary.isPartial)
        let control = try #require(items.first { $0.name == "Preview" })
        desktop.choose(control, on: mac)
        await desktop.approve(on: mac)
        desktop.returnToControls(on: mac)
        #expect(desktop.phase == .choose(items, .exactName))
        desktop.choose(control, on: mac)
        power.setScreenLocked(true)
        desktop.returnToControls(on: mac)
        #expect(desktop.overview == nil)
        #expect(!desktop.isBusy)
        #expect(windows.pressed.isEmpty)
        desktop.reset()
    }

    @Test("Only a safe search miss offers editing, and a switch of app erases it")
    func recoverSearch() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "missing control"
        await desktop.find(on: mac)
        #expect(desktop.canEdit)
        desktop.edit(on: mac)
        #expect(desktop.words == "missing control")
        #expect(desktop.phase == .idle)
        await desktop.find(on: mac)
        front.front = nil
        desktop.edit(on: mac)
        #expect(desktop.words.isEmpty && desktop.typed.isEmpty)
        #expect(!desktop.canEdit)
    }

    @Test("Mac dictation edits a draft and cannot approve or run a step")
    func voice() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let backend = FakeDictationBackend()
        desktop.dictate(on: mac, using: backend)
        try await waitUntil { desktop.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.volatile("Send"))
        try await waitUntil { desktop.draft.partial == "Send" }
        #expect(desktop.words.isEmpty)
        session.emit(.finalized("Preview"))
        try await waitUntil { desktop.words == "Preview" }
        #expect(!desktop.canStart)
        await desktop.find(on: mac)
        #expect(desktop.phase == .idle)
        await desktop.draft.stop()
        try await waitUntil { desktop.draft.phase == .idle }
        #expect(desktop.words == "Preview")
        #expect(windows.pressed.isEmpty)
        front.front = nil
        #expect(desktop.refreshDraft(on: mac) == nil)
        #expect(desktop.words.isEmpty)
    }

    @Test("Changing the target during microphone setup prevents capture")
    func interruptedVoice() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let backend = FakeDictationBackend()
        backend.suspendNextStartDuringPreparation()
        desktop.dictate(on: mac, using: backend)
        await backend.waitUntilPreparationEntered()
        #expect(desktop.draft.phase == .preparing)
        power.setScreenLocked(true)
        _ = desktop.refreshDraft(on: mac)
        backend.resumePreparation()
        try await waitUntil { desktop.draft.phase == .idle }
        #expect(!backend.isLastStartAuthorized)
        #expect(backend.openedMicrophoneCount == 0)
    }

    @Test("Editing a missing step retains only the remaining work")
    func editRemainingSteps() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then missing control then Search"
        await desktop.find(on: mac)
        await desktop.approve(on: mac)
        await desktop.next(on: mac)
        desktop.edit(on: mac)
        #expect(try desktop.preview.get().steps.map(\.value) == ["missing control", "Search"])
        #expect(windows.pressed == ["Preview"])
    }

    func waitUntil(
        _ condition: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    @Test("A Mac with no sharing or pairing asks for each step once [control:desktop-ask-local]")
    func local() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        #expect(!mac.isHosting && mac.activeSessionID == nil && mac.pairedPeers.isEmpty)
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.turnedOff))
        mac.turnAsk(true)
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        guard case .review(_, .press, .exactName) = desktop.phase else {
            Issue.record("No preview step, found \(desktop.phase)")
            return
        }
        #expect(windows.pressed.isEmpty)
        await desktop.approve(on: mac)
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        #expect(desktop.remaining.first?.value == "Search")
        await desktop.next(on: mac)
        desktop.typed = "a phrase"
        desktop.reviewText(on: mac)
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: a phrase"])
        #expect(desktop.words.isEmpty && desktop.typed.isEmpty && desktop.remaining.isEmpty)
    }

    @Test("The Ask outline leaves the control visible but a panel covers it [control:desktop-ask-outline]")
    func outline() throws {
        let window = DesktopAskWindow()
        let before = Set(NSApplication.shared.windows)
        let frame = CGRect(x: 100, y: 100, width: 90, height: 24)
        window.mark(frame)
        defer { window.mark(nil) }
        let added = Set(NSApplication.shared.windows).subtracting(before)
        let marker = try #require(added.first { $0 is NSPanel && $0.isVisible })
        #expect(marker.ignoresMouseEvents)

        let point = CGPoint(x: frame.midX, y: frame.midY)
        let outline = ListedWindow(ownerPID: 1, layer: marker.level.rawValue, bounds: frame)
        let panel = ListedWindow(ownerPID: 1, layer: NSWindow.Level.floating.rawValue, bounds: frame)
        let app = ListedWindow(ownerPID: 2, layer: 0, bounds: frame)
        #expect(PointOwner.owner(at: point, in: [outline, app], ownPID: 1) == .app(2))
        #expect(PointOwner.owner(at: point, in: [outline, panel, app], ownPID: 1) == .ownApp)
    }

    @Test("An AI suggestion needs selection and approval [control:desktop-ask-ai]")
    func suggestions() async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "see the draft"
        await desktop.find(on: mac)
        guard case let .choose(choices, .model) = desktop.phase else {
            Issue.record("No model choice, found \(desktop.phase)")
            return
        }
        let target = try #require(choices.first)
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        desktop.choose(target, on: mac)
        #expect(desktop.phase == .review(target, .press, .model))
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
    }

    enum Change: CaseIterable { case lock, password, switchApp, disabled, cancelled, connect, cover, viewOnly }

    @Test("A stale local approval does nothing [control:desktop-ask-stop]", arguments: Change.allCases)
    func stale(_ change: Change) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        guard case .review = desktop.phase else {
            Issue.record("No approval to interrupt")
            return
        }
        switch change {
        case .lock: power.setScreenLocked(true)
        case .password: power.setSecureEventInputEnabled(true)
        case .switchApp: front.front = nil
        case .disabled: mac.turnAsk(false)
        case .cancelled: desktop.cancel()
        case .connect: mac.activeSessionID = UUID()
        case .cover: windows.cover { $0.title == "Send" }
        case .viewOnly: mac.isViewOnly = true
        }
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        #expect(!desktop.isBusy && desktop.words.isEmpty && desktop.remaining.isEmpty)
    }

    @Test("Show Only and guarded buttons never press [control:desktop-ask-show]")
    func guarded() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for name in ["Send", "Preview"] {
            mac.showAskTargetsOnly(name == "Preview")
            desktop.words = name
            await desktop.find(on: mac)
            guard case .show = desktop.phase else {
                Issue.record("Missing manual step")
                return
            }
            await desktop.approve(on: mac)
            desktop.reset()
        }
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    enum MenuChange: CaseIterable {
        case none, renamed, disabled, changedAction, lostFocus, locked, stopped
    }

    @Test("A reviewed menu command is bound to one live command and one approval", arguments: MenuChange.allCases)
    func menu(_ change: MenuChange) async throws {
        let menus = FakeMenus([FakeItem("File", items: [
            FakeItem("Save", action: "save:", key: "S"), FakeItem("Save As", isEnabled: false)
        ])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.mode = .menus
        desktop.words = "Save"
        await desktop.find(on: mac)
        guard case let .menus(matches) = desktop.phase else { Issue.record("No menu results")
            return
        }
        let unavailable = try #require(matches.rows.first { !$0.isAvailable })
        await desktop.reviewMenu(unavailable, on: mac)
        #expect(desktop.phase == .menus(matches))
        let save = try #require(matches.rows.first { $0.command.title == "Save" })
        #expect(save.command.fullPath == "File ▸ Save")
        await desktop.reviewMenu(save, on: mac)
        #expect(desktop.phase == .menuReview(save))
        #expect(menus.pressed.isEmpty)
        switch change {
        case .none: break
        case .renamed: menus.change("Save") { $0.title = "Replace" }
        case .disabled: menus.change("Save") { $0.isEnabled = false }
        case .changedAction: menus.change("Save") { $0.action = "other:" }
        case .lostFocus: menus.state.withLock { $0.isFrontmost = false }
        case .locked: power.setScreenLocked(true)
        case .stopped: desktop.cancel()
        }
        await desktop.approveMenu(on: mac)
        await desktop.approveMenu(on: mac)
        #expect(menus.pressed == (change == .none ? ["Save"] : []))
        #expect(!desktop.isBusy)
    }

    @Test("Read-only menu discovery can show a shortcut without preparing a press")
    func menuGuidance() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Save", key: "S")])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        mac.showAskTargetsOnly(true)
        let desktop = mac.ask.services.desktop
        desktop.mode = .menus
        desktop.words = "Save"
        await desktop.find(on: mac)
        guard case let .menus(matches) = desktop.phase else { Issue.record("No results")
            return
        }
        let row = try #require(matches.rows.first)
        #expect(row.shortcut?.key == "S")
        await desktop.reviewMenu(row, on: mac)
        await desktop.approveMenu(on: mac)
        #expect(desktop.phase == .menus(matches))
        #expect(menus.pressed.isEmpty)
        desktop.reset()
    }
}

extension DesktopAskTests {
    @Test("An incomplete dialog counts only controls with positions and known switch states")
    func partialDialog() throws {
        let controls: [ScreenControl] = [
            .init(id: 0, name: "Private text", kind: .onOffSwitch, isOn: true),
            .init(id: 1, name: "Unknown", kind: .onOffSwitch),
            .init(id: 2, name: "Off", kind: .onOffSwitch, isOn: false),
            .init(id: 3, name: "Missing", kind: .field)
        ]
        let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.dialog"), name: "Dialog")
        let reading = ScreenReading(app: app, controls: controls, isQuestion: true)
        let summary = DesktopOverview(reading: reading, controls: Array(controls.prefix(3)))
        #expect(summary.heading == "3 controls in the open dialog")
        #expect(summary.counts == [.onOffSwitch: 3])
        #expect(summary.switchesOn == 1 && summary.switchesOff == 1)
        #expect(summary.isPartial)
    }
}

extension DesktopAskTests {
    @Test("Pause releases the old target. Resume must read the current window and ask again")
    func resumeFromNewReading() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        guard case let .review(control, _, _) = desktop.phase else {
            Issue.record("Expected review")
            return
        }
        desktop.pause(on: mac)
        #expect(desktop.isPaused)
        #expect(desktop.frame(of: control) == nil)
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        windows.edit("AXButton") { $0.title = "Archive" }
        await desktop.resume(on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        desktop.edit(on: mac)
        #expect(try desktop.preview.get().steps.map(\.value) == ["Preview", "Search"])
        #expect(windows.pressed.isEmpty)
    }

    @Test("A pause keeps only the unexecuted plan while the same app is authorized", arguments: [true, false])
    func resumeWork(change: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then Preview"
        await desktop.find(on: mac)
        await desktop.approve(on: mac)
        await desktop.next(on: mac)
        desktop.pause(on: mac)
        #expect(desktop.isPaused)
        #expect(desktop.number == 2 && desktop.total == 2)
        if change { power.setScreenLocked(true) }
        await desktop.resume(on: mac)
        #expect(windows.pressed == ["Preview"])
        if change {
            #expect(!desktop.isBusy && desktop.words.isEmpty && desktop.remaining.isEmpty)
        } else {
            #expect(desktop.canPause)
            await desktop.approve(on: mac)
            #expect(windows.pressed == ["Preview", "Preview"])
        }
        desktop.reset()
    }
}

extension DesktopAskTests {
    @Test("Edit keeps only the steps that still need a decision and never sends a draft")
    func editBeforeApproval() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then Preview then Search"
        await desktop.find(on: mac)
        await desktop.approve(on: mac)
        await desktop.next(on: mac)
        desktop.revise(on: mac)
        await desktop.approve(on: mac)
        #expect(try desktop.preview.get().steps.map(\.value) == ["Preview", "Search"])
        #expect(windows.pressed == ["Preview"])
        desktop.words = "Search"
        await desktop.find(on: mac)
        desktop.typed = "summer then winter"
        desktop.reviewText(on: mac)
        desktop.revise(on: mac)
        await desktop.approve(on: mac)
        #expect(desktop.typed == "summer then winter")
        #expect(windows.state.withLock { $0.typed.isEmpty })
        desktop.cancel()
        #expect(desktop.typed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("A window question has evidence, refreshes on request and cannot authorize a step")
    func question() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.mode = .explore
        desktop.words = "Where is Preview?"
        await desktop.find(on: mac)
        #expect(desktop.words == "Where is Preview?")
        guard case let .choose(items, _) = desktop.phase else {
            Issue.record("Expected controls")
            return
        }
        let answer = WindowAnswer(desktop.words, controls: items, kind: nil, partial: false)
        let target = try #require(answer.evidence.first)
        #expect(target.name == "Preview")
        desktop.choose(target, on: mac)
        await desktop.approve(on: mac)
        desktop.returnToControls(on: mac)
        windows.edit("AXButton") { $0.title = "Archive" }
        await desktop.refreshControls(on: mac)
        guard case let .choose(latest, _) = desktop.phase else {
            Issue.record("Expected updated controls")
            return
        }
        #expect(WindowAnswer(desktop.words, controls: latest, kind: nil, partial: false).evidence.isEmpty)
        power.setScreenLocked(true)
        await desktop.refreshControls(on: mac)
        #expect(desktop.overview == nil && desktop.words.isEmpty)
        #expect(windows.pressed.isEmpty)
    }
}
