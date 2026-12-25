import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("The Mac Cursor Follows the Choice of the Phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostMacCursorTests {
    @Test("Only a phone that can choose starts with no Mac cursor [control:host-cursor-start]")
    func startDependsOnTheAgreedFeature() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.send(.setMacCursorShown(false))
        try await harness.send(.ping(timestampMs: 1))
        try await harness.awaitPong(timestampMs: 1)
        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID == nil }

        let port = try #require(harness.controller.listeningPort)
        let older = ClientQuicTransport(clientStaticKey: harness.clientKey)
        _ = try await older.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let hello = HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: .v1Baseline.subtracting(.macCursorChoice)
        )
        try await older.sendFrame(WireFrame(channel: .control, payload: ControlMessage.hello(hello).encode()))
        try await waitUntilMain { await harness.captureSource.startsWithCursor.count == 2 }

        #expect(await harness.captureSource.startsWithCursor == [false, true])
        await older.close()
    }

    @Test("A choice changes the picture of the Session and stays for the next display [control:host-cursor-live]")
    func choiceStaysForTheNextDisplay() async throws {
        let harness = try await twoDisplayHarness()
        defer { Task { await harness.stop() } }

        try await harness.send(.setMacCursorShown(true))
        try await waitUntilMain { await harness.captureSource.updatesOfCursor == [true] }
        let startsBefore = await harness.captureSource.startsWithCursor
        _ = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }

        #expect(startsBefore == [false])
        #expect(await harness.captureSource.startsWithCursor == [false, true])
        #expect(await harness.captureSource.updatesOfCursor == [true])
    }

    @Test("A window follows the choice too [control:host-cursor-window]")
    func windowFollowsTheChoice() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            windows: [notesWindow()]
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.send(.listWindows(requestID: UUID()))
        let window = try #require(await harness.awaitMessage { message -> [WindowDescriptor]? in
            if case let .windowList(_, _, windows) = message { windows } else { nil }
        }.first)

        _ = try await harness.requestSurface { .focusWindow(requestID: $0, identity: window.identity) }
        let starts = await harness.captureSource.startsWithCursor
        try await harness.send(.setMacCursorShown(true))
        try await waitUntilMain { await harness.captureSource.updatesOfCursor == [true] }

        #expect(starts == [false, false])
        #expect(await harness.captureSource.startsWithCursor == starts)
    }

    private func notesWindow() throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 7, ownerPID: 500, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            scaleFactor: 2
        )
    }

    @Test("Input continues while macOS changes the picture [control:host-cursor-input]")
    func inputContinuesDuringTheChange() async throws {
        let harness = try await twoDisplayHarness()
        defer { Task { await harness.stop() } }
        await harness.captureSource.holdNextUpdate()
        try await harness.send(.setMacCursorShown(true))
        await harness.captureSource.awaitHeldUpdate()

        try await harness.send(.ping(timestampMs: 5))
        try await harness.awaitPong(timestampMs: 5)

        #expect(harness.controller.isCaptureActive)
        await harness.captureSource.releaseHeldUpdate()
    }

    @Test("A refused change keeps the picture and tells the Mac [control:host-cursor-refused]")
    func refusedChangeKeepsThePicture() async throws {
        let harness = try await twoDisplayHarness()
        defer { Task { await harness.stop() } }
        await harness.captureSource.refuseNextUpdate()

        try await harness.send(.setMacCursorShown(true))
        try await waitUntilMain { harness.controller.lastError != nil }

        #expect(harness.controller.lastError?.area == .session)
        #expect(harness.controller.lastErrorMessage
            == "This Mac could not change the pointer in the picture. Choose a display on the phone.")
        #expect(harness.controller.isCaptureActive)
    }

    @Test("A display, a choice or an end takes the notice about the pointer away [control:host-cursor-notice-ends]")
    func noticeEndsWithTheNextStep() async throws {
        let harness = try await twoDisplayHarness()
        defer { Task { await harness.stop() } }
        try await refuseTheCursor(on: harness)

        _ = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }
        #expect(harness.controller.lastError == nil)
        #expect(await harness.captureSource.startsWithCursor == [false, true])

        harness.controller.lastError = .careLogFailure
        try await harness.send(.setMacCursorShown(false))
        try await waitUntilMain { await harness.captureSource.updatesOfCursor.last == false }
        #expect(harness.controller.lastError == .careLogFailure)

        try await refuseTheCursor(on: harness)
        try await harness.send(.setMacCursorShown(false))
        try await waitUntilMain { harness.controller.lastError == nil }

        try await refuseTheCursor(on: harness)
        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID == nil }
        #expect(harness.controller.lastError == nil)
    }

    private func refuseTheCursor(on harness: BiometricUnlockTestHarness) async throws {
        await harness.captureSource.refuseNextUpdate()
        try await harness.send(.setMacCursorShown(true))
        try await waitUntilMain { harness.controller.lastError == .pointerChangeRefused }
    }

    private func twoDisplayHarness() async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [1, 2].map {
                DisplayDescriptor(id: $0, name: "Display \($0)", width: 640, height: 360, scaleFactor: 2)
            }
        )
        _ = try await harness.awaitNextSurfaceOutcome()
        return harness
    }
}
