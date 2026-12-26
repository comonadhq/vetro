import AccessibilityReader
import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@MainActor
private final class FakeHostPasteboard: HostPasteboardAccessing {
    private(set) var changeCount: Int
    private var storedText: String?
    private(set) var writeCount = 0

    init(initialText: String? = nil, initialChangeCount: Int = 1) {
        storedText = initialText
        changeCount = initialChangeCount
    }

    func readString() -> String? {
        storedText
    }

    func writeString(_ text: String) -> Int? {
        writeCount += 1
        storedText = text
        changeCount += 1
        return changeCount
    }

    func simulateLocalCopy(_ text: String) {
        storedText = text
        changeCount += 1
    }
}

@MainActor
final class FakeFrontmostAppObserver: FrontmostApplicationObserving {
    var frontmostBundleID: String?
    var front: FrontApp?
    var frontmostProcessID: Int32?
    private(set) var isObserving = false
    private var onChange: (@MainActor (String?) -> Void)?

    init(initialBundleID: String? = nil) {
        frontmostBundleID = initialBundleID
    }

    func frontApp() -> FrontApp? {
        front
    }

    func startObserving(onChange: @escaping @MainActor (String?) -> Void) {
        isObserving = true
        self.onChange = onChange
    }

    func stopObserving() {
        isObserving = false
        onChange = nil
    }

    func activate(bundleID: String?) {
        frontmostBundleID = bundleID
        onChange?(bundleID)
    }
}

private struct ReceivedHostClipboard: Equatable, Sendable {
    let generation: UInt64
    let revision: UInt64
    let text: String
}

private struct HostB05S3Fixture {
    let pasteboard: FakeHostPasteboard
    let clipboardClock: HostManualClock
    let frontmostObserver: FakeFrontmostAppObserver
    let injector: StubHIDInjector
    let controller: HostSessionController
    let client: ClientQuicTransport
    let surfaceRevision: UInt64

    @MainActor
    func tearDown() async {
        await client.close()
        await controller.stopHosting()
    }
}

@Suite("Host Clipboard Sync and Frontmost App Bundle ID", .serialized)
@MainActor
struct HostClipboardAndShortcutTests {
    @Test("Host auto-syncs NSPasteboard changes without echo loops [control:host-clipboard-auto-sync-no-echo]")
    func hostClipboardAutoSyncWithoutEchoLoop() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.Terminal")
        defer { Task { await fixture.tearDown() } }

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setClipboardSync(enabled: true, generation: 1), on: fixture.client)
        await fixture.clipboardClock.waitForSleeps(1)

        fixture.pasteboard.simulateLocalCopy("copied on mac")
        fixture.clipboardClock.advance(by: .milliseconds(400))

        let hostClip = try await receiveControlMatching(on: fixture.client) { message -> ReceivedHostClipboard? in
            if case let .clipboardFromHost(generation, revision, text) = message {
                return ReceivedHostClipboard(generation: generation, revision: revision, text: text)
            }
            return nil
        }
        #expect(hostClip == ReceivedHostClipboard(generation: 1, revision: 1, text: "copied on mac"))

        let pushID = UUID()
        try await sendControl(.clipboardPush(requestID: pushID, text: "pushed from iphone"), on: fixture.client)
        let pushResult = try await receiveControlMatching(on: fixture.client) { message -> ClipboardPushResult? in
            if case let .clipboardPushResult(id, result) = message, id == pushID {
                return result
            }
            return nil
        }
        #expect(pushResult == .applied)
        #expect(fixture.pasteboard.readString() == "pushed from iphone")
        #expect(fixture.pasteboard.writeCount == 1)

        await fixture.clipboardClock.waitForSleeps(2)
        fixture.clipboardClock.advance(by: .milliseconds(400))

        let duplicateResult = try await pushClipboard(id: pushID, text: "pushed from iphone", on: fixture.client)
        #expect(duplicateResult == .duplicate)
        #expect(fixture.pasteboard.writeCount == 1)

        fixture.pasteboard.simulateLocalCopy("copied on mac again")
        await fixture.clipboardClock.waitForSleeps(3)
        fixture.clipboardClock.advance(by: .milliseconds(400))

        let nextClip = try await receiveControlMatching(on: fixture.client) { message -> ReceivedHostClipboard? in
            if case let .clipboardFromHost(generation, revision, text) = message {
                return ReceivedHostClipboard(generation: generation, revision: revision, text: text)
            }
            return nil
        }
        #expect(nextClip == ReceivedHostClipboard(generation: 1, revision: 2, text: "copied on mac again"))
    }

    @Test(
        "On a full connection, only one clipboard message waits [control:host-clipboard-one-waits]",
        .timeLimit(.minutes(1))
    )
    func fullConnectionKeepsOneClipboardMessage() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.Terminal")
        defer { Task { await fixture.tearDown() } }
        let clock = fixture.clipboardClock
        let fullConnection = HostBoundedPauseGate()
        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setClipboardSync(enabled: true, generation: 1), on: fixture.client)
        await clock.waitForSleeps(1)
        try await #require(fixture.controller.sessionArbiter)
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                await fullConnection.pauseOnce()
                try await proceed()
            }

        try await fullConnection.releasingOnExit {
            fixture.pasteboard.simulateLocalCopy("text 1")
            clock.advance(by: .milliseconds(400))
            try await waitUntilMain { fixture.controller.productivity.isClipboardMessageOnItsWay }
            for (generation, sleeps) in [(UInt64(2), 2), (3, 4)] {
                try await sendControl(.setClipboardSync(enabled: true, generation: generation), on: fixture.client)
                await clock.waitForSleeps(sleeps)
                fixture.pasteboard.simulateLocalCopy("text \(generation)")
                clock.advance(by: .milliseconds(400))
                await clock.waitForSleeps(sleeps + 1)
            }
        }
        try await waitUntilMain { !fixture.controller.productivity.isClipboardMessageOnItsWay }
        clock.advance(by: .milliseconds(400))

        var texts: [String] = []
        while texts.last != "text 3" {
            let text = try await receiveControlMatching(on: fixture.client) { message -> String? in
                if case let .clipboardFromHost(_, _, text) = message { text } else { nil }
            }
            texts.append(text)
        }
        #expect(texts == ["text 1", "text 3"])
    }

    @Test("Host blocks Client clipboard push in View-Only mode [control:host-clipboard-viewonly-blocked]")
    func hostBlocksClientClipboardPushInViewOnly() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.dt.Xcode")
        defer { Task { await fixture.tearDown() } }

        await fixture.controller.setViewOnly(true)
        _ = try await receiveControlMatching(on: fixture.client) { message -> Bool? in
            if case let .setInputEnabled(enabled) = message, !enabled {
                return true
            }
            return nil
        }

        let pushID = UUID()
        let result = try await pushClipboard(id: pushID, text: "blocked secret", on: fixture.client)
        #expect(result == .viewOnly)
        #expect(fixture.pasteboard.writeCount == 0)
        #expect(fixture.pasteboard.readString() == "initial mac text")
    }

    @Test("Host suppresses clipboard sync during Privacy Lock [control:host-clipboard-privacy-lock-stop]")
    func hostSuppressesClipboardDuringPrivacyLockAndDoesNotReplay() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.Safari")
        defer { Task { await fixture.tearDown() } }

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setClipboardSync(enabled: true, generation: 1), on: fixture.client)
        await fixture.clipboardClock.waitForSleeps(1)

        try await sendControl(.clientActivity(.privacyLocked), on: fixture.client)
        let stopped = await waitUntilCondition { !fixture.controller.isClipboardPollingActive }
        #expect(stopped)

        fixture.pasteboard.simulateLocalCopy("secret copied while locked")

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setClipboardSync(enabled: true, generation: 2), on: fixture.client)
        await fixture.clipboardClock.waitForSleeps(2)
        fixture.clipboardClock.advance(by: .milliseconds(400))

        fixture.pasteboard.simulateLocalCopy("safe copy after unlock")
        await fixture.clipboardClock.waitForSleeps(3)
        fixture.clipboardClock.advance(by: .milliseconds(400))

        let received = try await receiveControlMatching(on: fixture.client) { message -> (UInt64, String)? in
            if case let .clipboardFromHost(generation, _, text) = message {
                return (generation, text)
            }
            return nil
        }
        #expect(received.0 == 2)
        #expect(received.1 == "safe copy after unlock")
    }

    @Test("Host sends only frontmost bundle ID and gates shortcut keys [control:host-frontmost-app-bundle-id-only]")
    func hostSendsOnlyFrontmostBundleIDAndGatesShortcuts() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.Terminal")
        defer { Task { await fixture.tearDown() } }

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        let initial = try await receiveControlMatching(on: fixture.client) { message -> FrontmostAppBundleID?? in
            if case let .frontmostApp(bundle) = message {
                return .some(bundle)
            }
            return nil
        }
        #expect(try initial == FrontmostAppBundleID("com.apple.Terminal"))

        fixture.frontmostObserver.activate(bundleID: "com.apple.dt.Xcode")
        let switched = try await receiveControlMatching(on: fixture.client) { message -> FrontmostAppBundleID?? in
            if case let .frontmostApp(bundle) = message {
                return .some(bundle)
            }
            return nil
        }
        #expect(try switched == FrontmostAppBundleID("com.apple.dt.Xcode"))

        let buildStroke = ShortcutPreset.xcode.keyStroke(for: .build)
        for event in buildStroke.inputEvents {
            let stale = try SurfaceInput(surfaceRevision: fixture.surfaceRevision + 99, event: event).encode()
            try await fixture.client.sendFrame(WireFrame(channel: .input, payload: stale))
        }
        let validEvents = buildStroke.inputEvents
        for event in validEvents {
            let payload = try SurfaceInput(surfaceRevision: fixture.surfaceRevision, event: event).encode()
            try await fixture.client.sendFrame(WireFrame(channel: .input, payload: payload))
        }

        let injected = await waitUntilCondition { fixture.injector.recordedActions().count == 2 }
        #expect(injected)
        #expect(fixture.injector.recordedActions() == [
            .key(scancode: 0x0B, isDown: true, modifiers: [.command]),
            .key(scancode: 0x0B, isDown: false, modifiers: [])
        ])
    }

    @Test("Foreground lease renewal keeps unpolled clipboard changes and Privacy Lock stops app observer")
    func foregroundHeartbeatKeepsPendingClipboardAndPrivacyLockStopsObserver() async throws {
        let fixture = try await makeConnectedFixture(initialBundleID: "com.apple.Terminal")
        defer { Task { await fixture.tearDown() } }

        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await sendControl(.setClipboardSync(enabled: true, generation: 1), on: fixture.client)
        await fixture.clipboardClock.waitForSleeps(1)

        fixture.pasteboard.simulateLocalCopy("copied before heartbeat")
        try await sendControl(.clientActivity(.foreground), on: fixture.client)
        try await Task.sleep(for: .milliseconds(30))
        fixture.clipboardClock.advance(by: .milliseconds(400))

        let synced = try await receiveControlMatching(on: fixture.client, timeout: .seconds(1)) { message -> String? in
            if case let .clipboardFromHost(_, _, text) = message {
                return text
            }
            return nil
        }
        #expect(synced == "copied before heartbeat")

        try await sendControl(.clientActivity(.privacyLocked), on: fixture.client)
        let stoppedObserver = await waitUntilCondition { !fixture.frontmostObserver.isObserving }
        #expect(stoppedObserver)
    }
}

private extension HostClipboardAndShortcutTests {
    func makeConnectedFixture(initialBundleID: String?) async throws -> HostB05S3Fixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let pasteboard = FakeHostPasteboard(initialText: "initial mac text", initialChangeCount: 1)
        let clipboardClock = HostManualClock()
        let frontmostObserver = FakeFrontmostAppObserver(initialBundleID: initialBundleID)
        let injector = StubHIDInjector()

        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: .milliseconds(350),
                clipboardClock: clipboardClock,
                frontmostAppObserver: frontmostObserver
            )
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await sendControl(
            .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)),
            on: client
        )
        let revision = try await receiveControlMatching(on: client) { message -> UInt64? in
            if case let .surfaceChanged(outcome) = message {
                return outcome.surfaceRevision
            }
            return nil
        }
        return HostB05S3Fixture(
            pasteboard: pasteboard,
            clipboardClock: clipboardClock,
            frontmostObserver: frontmostObserver,
            injector: injector,
            controller: controller,
            client: client,
            surfaceRevision: revision
        )
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func pushClipboard(id: UUID, text: String, on client: ClientQuicTransport) async throws -> ClipboardPushResult {
        try await sendControl(.clipboardPush(requestID: id, text: text), on: client)
        return try await receiveControlMatching(on: client) { message in
            if case let .clipboardPushResult(receivedID, result) = message, receivedID == id {
                return result
            }
            return nil
        }
    }

    func waitUntilCondition(
        timeout: Duration = .seconds(5),
        _ predicate: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if predicate() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return predicate()
    }

    func receiveControlMatching<T: Sendable>(
        on client: ClientQuicTransport,
        timeout: Duration = .seconds(5),
        extract: @escaping @Sendable (ControlMessage) -> T?
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                while true {
                    let frame = try await client.receiveFrame()
                    guard frame.channel == .control,
                          let message = try? ControlMessage.decode(frame.payload),
                          let matched = extract(message)
                    else {
                        continue
                    }
                    return matched
                }
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw NetworkAdapterError.requestTimedOut
            }
            guard let result = try await group.next() else {
                throw NetworkAdapterError.connectionClosed
            }
            group.cancelAll()
            return result
        }
    }
}
