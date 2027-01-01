import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@Suite("Host Text Focus")
@MainActor
struct HostTextFocusTests {
    private static let field = CGRect(x: 400, y: 260, width: 400, height: 70)
    private static let cursor = CGRect(x: 480, y: 270, width: 0, height: 54)
    nonisolated static let pencilTap: [InputEvent] = {
        let tip = PencilSample(point: TouchPoint(x: 0.5, y: 0.5), pressure: 0.5, altitudeAngle: 1, azimuthAngle: 0)
        return [.device(.pencil(.down([tip]))), .device(.pencil(.up([tip])))]
    }()

    @Test(
        "A focused field gives one report with its place, and a blur gives one empty report [control:host-text-focus]"
    )
    func fieldAndBlurGiveOneReportEach() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }

        mac.focus.focus(1, frame: Self.field, cursor: Self.cursor)
        let first = try #require(try await mac.nextReport())
        #expect(first.field == 1)
        #expect(!first.isPassword)
        #expect(try first.cursor == TextCursorPlace(
            surfaceRevision: mac.revision, left: 0.25, top: 0.25, right: 0.25, bottom: 0.3
        ))
        mac.focus.report()
        mac.focus.blur()
        #expect(try await mac.nextReport() == nil)

        mac.focus.focus(2, frame: Self.field.offsetBy(dx: 0, dy: 90))
        #expect(try await mac.nextReport()?.field == 2)
        #expect(mac.sentReports().count == 4)
    }

    @Test(
        "Password focus reports to modern peers and synthesizes during Secure Input [control:host-text-focus-password]"
    )
    func passwordFieldReportsPasswordFocusAndSynthesizesSecureInput() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        #expect(try await mac.nextReport()?.isPassword == false)

        mac.focus.focus(2, subrole: "AXSecureTextField", frame: Self.field, cursor: Self.cursor)
        let secureField = try #require(try await mac.nextReport())
        #expect(secureField.isPassword)
        #expect(secureField.isOneLine)
        #expect(secureField.cursor != nil)

        mac.focus.blur()
        #expect(try await mac.nextReport() == nil)

        mac.harness.powerPort.setSecureEventInputEnabled(true)
        let synthesized = try #require(try await mac.nextReport())
        #expect(synthesized.isPassword)
        #expect(synthesized.isOneLine)
        #expect(synthesized.cursor == nil)

        mac.harness.powerPort.setSecureEventInputEnabled(false)
        #expect(try await mac.nextReport() == nil)
        #expect(mac.sentBlocks().isEmpty)
    }

    @Test("Older peer without passwordTextFocus gets password block [control:host-text-focus-password-legacy]")
    func legacyPeerGetsBlockReasonAndNoField() async throws {
        let mac = try await FocusMac.start(features: .v1Baseline.subtracting(.passwordTextFocus))
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        #expect(try await mac.nextReport() != nil)

        mac.focus.focus(2, subrole: "AXSecureTextField", frame: Self.field)
        #expect(try await mac.nextReport() == nil)
        mac.harness.powerPort.setSecureEventInputEnabled(true)
        let reason = try await mac.harness.awaitMessage { message -> InputBlockReason?? in
            if case let .inputBlock(reason) = message { .some(reason) } else { nil }
        }
        #expect(reason == .passwordField)

        mac.harness.powerPort.setSecureEventInputEnabled(false)
        mac.focus.focus(3, frame: Self.field)
        #expect(try await mac.nextReport()?.field == 2)
        #expect(mac.sentBlocks() == [.passwordField, nil])
    }

    @Test("A field from the time of a block is reported at the end of the block [control:host-text-focus-after-block]")
    func fieldIsReportedAfterTheBlock() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        #expect(try await mac.nextReport()?.field == 1)
        await mac.harness.controller.setViewOnly(true)
        mac.focus.focus(2, frame: Self.field.offsetBy(dx: 0, dy: 90))
        #expect(try await mac.nextReport() == nil)
        await mac.harness.controller.setViewOnly(false)
        #expect(try await mac.nextReport()?.field == 2)
    }

    @Test("Secure input that ends late does not hide the next field [control:host-text-focus-late-end]")
    func lateEndOfSecureInput() async throws {
        let mac = try await FocusMac.start(
            features: .v1Baseline.subtracting(.passwordTextFocus),
            waits: HostWaits().with { $0.textFocusRead = .milliseconds(40) }
        )
        defer { Task { await mac.harness.stop() } }
        mac.harness.powerPort.setSecureEventInputEnabled(true)
        let reads = mac.focus.state.withLock(\.readCount)
        mac.focus.focus(1, frame: Self.field)
        try await waitUntilMain { mac.focus.state.withLock(\.readCount) > reads }
        mac.harness.powerPort.setSecureEventInputEnabled(false)
        #expect(try await mac.nextReport()?.field == 1)
    }

    @Test("A field outside the shown display gives no report [control:host-text-focus-hidden-field]")
    func hiddenFieldGivesNoReport() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        let reads = mac.focus.state.withLock(\.readCount)
        mac.focus.focus(1, frame: Self.field.offsetBy(dx: 5000, dy: 0))
        try await waitUntilMain { mac.focus.state.withLock(\.readCount) > reads }
        mac.focus.focus(2, role: "AXTextArea", frame: CGRect(x: 5400, y: 260, width: 400, height: 300))
        try await waitUntilMain { mac.focus.state.withLock(\.readCount) > reads + 1 }
        mac.focus.focus(3, frame: Self.field, cursor: Self.cursor)
        let report = try #require(try await mac.nextReport())
        #expect(report.field == 1)
        #expect(report.cursor != nil)
        #expect(mac.sentReports().count == 2)
    }

    @Test("A text cursor outside the picture keeps its field, with no place [control:host-text-focus-hidden-cursor]")
    func hiddenCursorKeepsTheField() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        let document = CGRect(x: 400, y: 0, width: 400, height: 5000)
        mac.focus.focus(1, role: "AXTextArea", frame: document, cursor: Self.cursor)
        let first = try #require(try await mac.nextReport())
        #expect(first.cursor != nil)

        mac.focus.state.withLock { $0.focused?.cursor = Self.cursor.offsetBy(dx: 0, dy: 4000) }
        mac.focus.report()
        #expect(try await mac.nextReport() == TextFocus(field: first.field, isOneLine: false, cursor: nil))
    }

    @Test("The Mac says when text is selected, for example a completion [control:host-text-focus-selection]")
    func selectionIsReported() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        let first = try #require(try await mac.nextReport())
        #expect(!first.hasSelection)

        mac.focus.focus(1, frame: Self.field, hasSelection: true)
        #expect(try await mac.nextReport() == TextFocus(
            field: first.field,
            isOneLine: true,
            hasSelection: true,
            cursor: first.cursor
        ))
    }

    @Test("A silent app is read again, and the field of the app before goes away [control:host-text-focus-silent-app]")
    func silentAppIsReadAgain() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        #expect(try await mac.nextReport()?.field == 1)

        mac.focus.state.withLock { $0.failure = .noAnswer }
        mac.observer.frontmostProcessID = 72
        mac.observer.activate(bundleID: "com.example.other")
        #expect(try await mac.nextReport() == nil)
        mac.focus.state.withLock { $0.failure = nil }
        #expect(try await mac.nextReport()?.field == 2)

        mac.focus.state.withLock { $0.failure = .noAnswer }
        mac.focus.focus(3, frame: Self.field.offsetBy(dx: 0, dy: 90))
        let reads = mac.focus.state.withLock(\.readCount)
        try await waitUntilMain { mac.focus.state.withLock(\.readCount) > reads }
        mac.focus.state.withLock { $0.failure = nil }
        #expect(try await mac.nextReport()?.field == 3)
    }

    @Test("With one window on the phone, only a field of that window counts [control:host-text-focus-window]")
    func onlyTheShownWindowCounts() async throws {
        let frame = CGRect(x: 40, y: 40, width: 800, height: 600)
        let mac = try await FocusMac.start(window: frame, of: 71)
        defer { Task { await mac.harness.stop() } }
        let shown = FocusedWindow(element: FakeFocus.element(8), frame: frame)
        let other = FocusedWindow(element: FakeFocus.element(9), frame: frame.offsetBy(dx: 30, dy: 30))
        let field = CGRect(x: 100, y: 100, width: 200, height: 24)

        mac.focus.focus(1, frame: field, window: shown)
        let reads = mac.focus.state.withLock(\.readCount)
        try await waitUntilMain { mac.focus.state.withLock(\.readCount) > reads }
        try await mac.harness.captureSource.emitWindowFrame(in: frame)
        #expect(try await mac.nextReport()?.cursor != nil)
        mac.focus.focus(2, frame: field, window: other)
        #expect(try await mac.nextReport() == nil)
        mac.focus.focus(3, frame: field, window: shown)
        #expect(try await mac.nextReport() != nil)

        mac.observer.frontmostProcessID = 72
        mac.observer.activate(bundleID: "com.example.other")
        #expect(try await mac.nextReport() == nil)
    }

    @Test("A new window is read again, also after an app that stayed silent [control:host-text-focus-new-window]")
    func newWindowIsReadAfterASilentApp() async throws {
        let frame = CGRect(x: 40, y: 40, width: 800, height: 600)
        let mac = try await FocusMac.start(
            window: frame,
            of: 71,
            showsWindow: false,
            waits: .short.with { $0.silentAppReads = Array(repeating: .milliseconds(5), count: 3) }
        )
        defer { Task { await mac.harness.stop() } }
        let reads = { mac.focus.state.withLock(\.readCount) }
        let first = reads()
        mac.focus.state.withLock { $0.failure = .noAnswer }
        mac.focus.focus(
            1,
            frame: CGRect(x: 100, y: 100, width: 200, height: 24),
            window: FocusedWindow(element: FakeFocus.element(8), frame: frame)
        )
        try await waitUntilMain(timeout: .seconds(8)) { reads() >= first + 4 }
        mac.focus.state.withLock { $0.failure = nil }
        mac.harness.controller.waits = .short

        try await mac.showFirstWindow()
        try await waitUntilMain { reads() > first + 4 }
        try await mac.harness.captureSource.emitWindowFrame(in: frame)
        #expect(try await mac.nextReport()?.cursor != nil)
    }

    @Test("Each new front app is watched, and the end of the Session ends the watch [control:host-text-focus-watch]")
    func newAppMovesTheWatch() async throws {
        let mac = try await FocusMac.start()
        try await waitUntilMain { mac.focus.state.withLock(\.watchedProcesses) == [71] }
        mac.observer.frontmostProcessID = 72
        mac.observer.activate(bundleID: "com.example.other")
        try await waitUntilMain { mac.focus.state.withLock(\.watchedProcesses) == [71, 72] }
        #expect(mac.focus.state.withLock(\.stoppedProcesses) == [71])

        await mac.harness.stop()
        try await waitUntilMain { mac.focus.state.withLock(\.stoppedProcesses) == [71, 72] }
    }

    @Test("The own windows of the Host are not read, and they give no field [control:host-text-focus-own-window]")
    func ownWindowsAreNotRead() async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field)
        #expect(try await mac.nextReport() != nil)
        try await waitUntilMain { mac.harness.controller.productivity.textFocus.readTask == nil }
        let reads = mac.focus.state.withLock(\.readCount)

        mac.observer.frontmostProcessID = ProcessInfo.processInfo.processIdentifier
        mac.observer.activate(bundleID: "com.example.host")
        #expect(try await mac.nextReport() == nil)
        #expect(mac.focus.state.withLock(\.readCount) == reads)
        #expect(mac.focus.state.withLock(\.watchedProcesses) == [71])
    }

    @Test(
        "Typed text and a tap of the Pencil read the text cursor again [control:host-text-focus-after-input]",
        arguments: [[InputEvent.typedText("hello")], Self.pencilTap]
    )
    func inputReadsTheCursorAgain(events: [InputEvent]) async throws {
        let mac = try await FocusMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.focus.focus(1, frame: Self.field, cursor: Self.cursor)
        let before = try #require(try await mac.nextReport())
        mac.focus.state.withLock { $0.focused?.cursor = Self.cursor.offsetBy(dx: 60, dy: 0) }

        for event in events {
            try await mac.type(event)
        }
        let after = try #require(try await mac.nextReport())
        #expect(after.field == before.field)
        #expect(try #require(after.cursor).left > #require(before.cursor).left)
    }

    @Test("A phone without the feature gets no report")
    func olderPhoneGetsNoReport() async throws {
        let mac = try await FocusMac.start(features: .v1Baseline.subtracting(.textEntry))
        defer { Task { await mac.harness.stop() } }
        #expect(mac.focus.state.withLock(\.watchedProcesses).isEmpty)
    }
}

@MainActor
private struct FocusMac {
    let harness: BiometricUnlockTestHarness
    let focus: FakeFocus
    let observer: FakeFrontmostAppObserver
    let revision: UInt64

    static func start(
        features: ProtocolFeatureSet = .v1Baseline,
        window: CGRect? = nil,
        of owner: Int32 = 71,
        showsWindow: Bool = true,
        waits: HostWaits = .short
    ) async throws -> Self {
        let focus = FakeFocus()
        let observer = FakeFrontmostAppObserver(initialBundleID: "com.example.editor")
        observer.frontmostProcessID = 71
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            windows: window.map { try [entry(at: $0, of: owner)] } ?? [],
            sendHello: false,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, textFocusPort: focus),
            waits: waits
        )
        let hello = HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: features)
        try await send(.hello(hello), on: harness)
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        try await send(.clientActivity(.foreground), on: harness)
        try await send(.ping(timestampMs: 1), on: harness)
        try await harness.awaitPong(timestampMs: 1)
        let mac = Self(harness: harness, focus: focus, observer: observer, revision: revision)
        if features.contains(.textEntry) {
            #expect(try await mac.nextReport() == nil)
        }
        if window != nil, showsWindow {
            try await mac.showFirstWindow()
        }
        return mac
    }

    private static func entry(at frame: CGRect, of owner: Int32) throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 7777, ownerPID: owner, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: "com.example.editor",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(
                x: frame.minX, y: frame.minY, width: frame.width, height: frame.height
            ),
            scaleFactor: 2
        )
    }

    func showFirstWindow() async throws {
        try await Self.send(.listWindows(requestID: UUID()), on: harness)
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let identity = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)
        try await Self.send(.focusWindow(requestID: UUID(), identity: identity), on: harness)
        try await waitUntilMain { await harness.captureSource.windowStartCallCount() == 1 }
    }

    func nextReport() async throws -> TextFocus? {
        try await harness.awaitMessage { message -> TextFocus?? in
            if case let .textFocus(focus) = message { .some(focus) } else { nil }
        }
    }

    func type(_ event: InputEvent) async throws {
        let payload = try SurfaceInput(surfaceRevision: revision, event: event).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: payload))
    }

    func sentReports() -> [TextFocus?] {
        messages().compactMap { if case let .textFocus(focus) = $0 { .some(focus) } else { nil } }
    }

    func sentBlocks() -> [InputBlockReason?] {
        messages().compactMap { if case let .inputBlock(reason) = $0 { .some(reason) } else { nil } }
    }

    private func messages() -> [ControlMessage] {
        harness.capturedWirePayloads().compactMap { try? ControlMessage.decode($0) }
    }

    private static func send(_ message: ControlMessage, on harness: BiometricUnlockTestHarness) async throws {
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
