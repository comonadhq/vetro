import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

private actor CountedSoundSource: SystemAudioSource {
    private(set) var startCount = 0
    private(set) var isRunning = false

    func start(onPCM _: @escaping @Sendable (CapturedAudioPCM) -> Void) async throws(CaptureError) {
        startCount += 1
        isRunning = true
    }

    func stop() async {
        isRunning = false
    }
}

@Suite("Host Sharing Stop", .timeLimit(.minutes(1)))
@MainActor
struct HostSharingStopTests {
    private static let front = "com.example.editor"
    private static let laterFront = "com.example.diary"

    @Test(
        "A stop on the Mac also ends the sound, the copies and the app name [control:host-user-stop-streams]"
    )
    func stopEndsEachStream() async throws {
        let sound = CountedSoundSource()
        let pasteboard = FakeHostPasteboard(initialText: "earlier", initialChangeCount: 1)
        let observer = FakeFrontmostAppObserver(initialBundleID: Self.front)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: .milliseconds(5),
                frontmostAppObserver: observer
            ),
            audioSource: sound
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.send(.clientActivity(.foreground))
        try await harness.send(.setClipboardSync(enabled: true, generation: 1))
        try await harness.send(.setAudioEnabled(true))
        #expect(try await nextSoundIsOn(harness))

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        #expect(try await !nextSoundIsOn(harness))
        pasteboard.simulateLocalCopy("private")
        observer.activate(bundleID: Self.laterFront)
        try await harness.send(.setAudioEnabled(false))
        try await harness.send(.setAudioEnabled(true))
        try await Task.sleep(for: .milliseconds(100))
        try await harness.send(.ping(timestampMs: 1))
        try await harness.awaitPong(timestampMs: 1)

        #expect(await sound.startCount == 1)
        #expect(await !sound.isRunning)
        #expect(sent(harness) == Sent(copies: [], apps: [Self.front]))

        try await harness.send(.clientActivity(.foreground))
        _ = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        while try await !nextSoundIsOn(harness) {}
        pasteboard.simulateLocalCopy("shared again")
        let copy = try await harness.awaitMessage { message -> String? in
            if case let .clipboardFromHost(_, _, text) = message { text } else { nil }
        }

        #expect(copy == "shared again")
        #expect(await sound.isRunning)
        #expect(sent(harness).apps == [Self.front, Self.laterFront])
    }

    @Test("A stop on the Mac also holds for the names in the next Session [control:host-user-stop-next-session]")
    func stopHoldsInTheNextSession() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { !harness.controller.isCaptureActive }
        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID == nil }

        let phone = ClientQuicTransport(clientStaticKey: harness.clientKey)
        let port = try #require(harness.controller.listeningPort)
        _ = try await phone.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let hello = HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        try await phone.sendFrame(WireFrame(channel: .control, payload: ControlMessage.hello(hello).encode()))
        try await waitUntilMain { harness.controller.surfaceState.lastSentInputBlock == .sharingStopped }

        #expect(!harness.controller.makeNamesMayLeave()())
        await phone.close()
    }

    private struct Sent: Equatable {
        var copies: [String] = []
        var apps: [String] = []
    }

    private func sent(_ harness: BiometricUnlockTestHarness) -> Sent {
        harness.capturedWirePayloads().reduce(into: Sent()) { sent, payload in
            switch try? ControlMessage.decode(payload) {
            case let .clipboardFromHost(_, _, text): sent.copies.append(text)
            case let .frontmostApp(app): sent.apps.append(app?.value ?? "")
            default: break
            }
        }
    }

    private func nextSoundIsOn(_ harness: BiometricUnlockTestHarness) async throws -> Bool {
        try await harness.awaitMessage { message -> Bool? in
            switch message {
            case .audioState(.streaming): true
            case .audioState(.silent): false
            default: nil
            }
        }
    }
}
