import CapturePipeline
import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

@Suite("A Session before its first picture", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostBeforeFirstPictureTests {
    @Test("Paste to Mac waits for the first picture [control:host-first-picture-paste]")
    func pasteWaitsForThePicture() async throws {
        let pasteboard = FakeHostPasteboard(initialText: "on the Mac")
        let harness = try await start(pasteboard: pasteboard)
        defer { Task { await harness.stop() } }

        #expect(try await !sayHello(on: harness).inputEnabled)
        let sessionID = try #require(harness.controller.activeSessionID)
        #expect(await harness.controller.evaluateInteractiveAccess(forSession: sessionID) == .refusedViewOnly)
        #expect(harness.controller.currentInputBlock == .screenRecordingMissing)
        #expect(try await paste("too early", on: harness) == .viewOnly)
        #expect(pasteboard.text == "on the Mac")

        await harness.captureSource.releaseHeldStart()
        #expect(try await harness.awaitMessage(inputFlag))
        #expect(harness.controller.currentInputBlock == nil)
        #expect(try await paste("with no picture yet", on: harness) == .viewOnly)
        #expect(pasteboard.text == "on the Mac")

        try await sendPicture(on: harness)
        #expect(try await paste("after the picture", on: harness) == .applied)
        #expect(pasteboard.text == "after the picture")
    }

    @Test(
        "A first picture that fails takes no paste, and a display that works does [control:host-first-picture-failed]",
        arguments: [CaptureError.noDisplaysAvailable, .streamFailed("no picture")]
    )
    func failedPictureTakesNoPaste(error: CaptureError) async throws {
        let pasteboard = FakeHostPasteboard(initialText: "on the Mac")
        let harness = try await start(pasteboard: pasteboard, failure: error)
        defer { Task { await harness.stop() } }
        _ = try await sayHello(on: harness)
        await harness.captureSource.releaseHeldStart()
        #expect(try await harness.awaitNextSurfaceOutcome().surfaceRevision == 0)
        #expect(try await paste("with no picture", on: harness) == .viewOnly)
        #expect(pasteboard.text == "on the Mac")

        let chosen = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(chosen.surfaceRevision > 0)
        try await sendPicture(on: harness)
        #expect(try await paste("after the choice", on: harness) == .applied)

        await harness.captureSource.setDisplays([])
        let lost = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(lost.surfaceRevision == 0)
        #expect(try await paste("after a lost picture", on: harness) == .applied)
        #expect(pasteboard.text == "after a lost picture")
    }

    @Test("The Mac takes no file before the phone has a picture [control:host-first-picture-file]")
    func fileWaitsForThePicture() async throws {
        let phone = try await FilePhone(showsPicture: false)
        let file = try SparseFile(name: "notes.txt", bytes: 20)
        defer { file.remove() }
        #expect(await phone.send(file.url) == .failed(fileName: "notes.txt", failure: .viewOnly))
        #expect(phone.parts.isEmpty)

        try await showFirstPicture(on: phone.controller)
        #expect(await phone.send(file.url) == .saved(fileName: "notes.txt"))
        await phone.end()
    }

    @Test("A Vetro Display starts before the first picture [control:host-first-picture-vetro-display]")
    func vetroDisplayStartsInTheWait() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        _ = try await sayHello(on: harness)

        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: 2360, height: 1640),
            aspect: .viewport
        )
        let answer = try await harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }

        guard case let .display(info) = answer.surface else {
            Issue.record("Expected the Vetro Display, got \(answer)")
            return
        }
        #expect(info.isVirtual)
        await harness.captureSource.releaseHeldStart()
    }

    @Test("A locked Mac still offers Unlock before the first picture [control:host-first-picture-unlock]")
    func lockedMacOffersUnlockInTheWait() async throws {
        let pasteboard = FakeHostPasteboard(initialText: "on the Mac")
        let harness = try await start(isLocked: true, pasteboard: pasteboard, waits: .short)
        defer { Task { await harness.stop() } }

        #expect(try await sayHello(on: harness).inputEnabled)
        #expect(try await paste("on a locked Mac", on: harness) == .screenLocked)

        harness.powerPort.setScreenLocked(false)
        #expect(try await !harness.awaitMessage(inputFlag))
        #expect(try await paste("too early", on: harness) == .viewOnly)

        harness.powerPort.setScreenLocked(true)
        #expect(try await harness.awaitMessage(inputFlag))
        #expect(pasteboard.text == "on the Mac")
        await harness.captureSource.releaseHeldStart()
    }

    private func start(
        isLocked: Bool = false,
        pasteboard: FakeHostPasteboard = FakeHostPasteboard(),
        failure: CaptureError? = nil,
        waits: HostWaits = HostWaits()
    ) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: isLocked,
            expectedPasswordToUnlock: nil,
            sendHello: false,
            productivityServices: HostProductivityServices(pasteboard: pasteboard),
            waits: waits
        )
        harness.controller.firstPictureTime = .milliseconds(50)
        await harness.captureSource.holdNextStart(throwing: failure)
        return harness
    }

    private func sendPicture(on harness: BiometricUnlockTestHarness) async throws {
        try await harness.captureSource.emitDisplayFrame(timestampUs: 1000)
        try await waitUntilMain { harness.controller.phoneHadPicture }
    }

    private func sayHello(on harness: BiometricUnlockTestHarness) async throws -> WelcomePayload {
        try await harness.sendHello()
        let welcome = try await harness.awaitMessage { message in
            if case let .welcome(welcome) = message { welcome } else { nil }
        }
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        return welcome
    }

    private func paste(_ text: String, on harness: BiometricUnlockTestHarness) async throws -> ClipboardPushResult {
        let request = UUID()
        try await harness.send(.clipboardPush(requestID: request, text: text))
        return try await harness.awaitMessage { message in
            guard case let .clipboardPushResult(id, result) = message, id == request else {
                return nil
            }
            return result
        }
    }

    private func inputFlag(in message: ControlMessage) -> Bool? {
        if case let .setInputEnabled(isOn) = message { isOn } else { nil }
    }
}
