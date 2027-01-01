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
        #expect(try await paste("after the picture", on: harness) == .applied)
        #expect(pasteboard.text == "after the picture")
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
        let harness = try await start(isLocked: true, pasteboard: pasteboard)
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
        pasteboard: FakeHostPasteboard = FakeHostPasteboard()
    ) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: isLocked,
            expectedPasswordToUnlock: nil,
            sendHello: false,
            productivityServices: HostProductivityServices(pasteboard: pasteboard)
        )
        harness.controller.firstPictureTime = .milliseconds(100)
        await harness.captureSource.holdNextStart()
        return harness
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
