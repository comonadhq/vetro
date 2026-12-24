import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Surface Edge Recovery")
@MainActor
struct HostBiometricUnlockSurfaceEdgeTests {
    @Test("User-stopped focused Window skips display fallback and later unlock recovery")
    func userStoppedWindowSkipsDisplayFallbackAndUnlockRecovery() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: 7777, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: "Private",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 40, y: 40, width: 800, height: 600),
            scaleFactor: 2
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1],
            windows: [windowEntry]
        )
        defer { Task { await harness.stop() } }

        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let advertisedID = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)

        let selectWin = try ControlMessage.focusWindow(requestID: UUID(), identity: advertisedID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectWin))
        try await waitUntilMain {
            guard let surface = harness.controller.surfaceState.activeOutcome?.surface else { return false }
            if case let .window(info) = surface { return info.identity.windowID == 7777 }
            return false
        }

        let displayStartsBefore = await harness.captureSource.startCallCount()
        let windowStartsBefore = await harness.captureSource.windowStartCallCount()
        await harness.captureSource.simulateWindowInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await harness.controller.inputEngine.currentSurfaceState == .unavailable)
        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
        #expect(await harness.captureSource.windowStartCallCount() == windowStartsBefore)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()

        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
        #expect(await harness.captureSource.windowStartCallCount() == windowStartsBefore)
    }

    @Test("Deferred unlock recovery runs when the last pending surface activation ends")
    func deferredUnlockRecoveryRunsWhenLastSurfaceActivationEnds() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: 8888, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: "Editor",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 40, y: 40, width: 800, height: 600),
            scaleFactor: 2
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1],
            windows: [windowEntry]
        )
        defer { Task { await harness.stop() } }

        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let advertisedID = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)

        let selectWin = try ControlMessage.focusWindow(requestID: UUID(), identity: advertisedID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectWin))
        try await waitUntilMain {
            guard let surface = harness.controller.surfaceState.activeOutcome?.surface else { return false }
            if case let .window(info) = surface { return info.identity.windowID == 8888 }
            return false
        }
        let windowStartsBefore = await harness.captureSource.windowStartCallCount()

        let token = harness.controller.beginPendingSurfaceActivation()
        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()

        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()
        #expect(harness.controller.isCaptureActive == false)

        let sessionID = try #require(harness.controller.activeSessionID)
        await harness.controller.endPendingSurfaceActivation(token, sessionID: sessionID)
        try await waitUntilMain {
            await harness.captureSource.windowStartCallCount() == windowStartsBefore + 1
                && harness.controller.isCaptureActive
        }
        if case let .window(restored) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(restored.identity.windowID == 8888)
        } else {
            Issue.record("Expected focused window restored after last activation ended")
        }
    }

    @Test("User stop during window unlock restoration suppresses full-display fallback")
    func userStopDuringWindowRestorationSuppressesDisplayFallback() async throws {
        let harness = try await startFocusedWindowHarness(windowID: 9101, title: "SecretDoc")
        defer { Task { await harness.stop() } }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        let displayStartsBefore = await harness.captureSource.startCallCount()
        await harness.captureSource.fireUserStopDuringNextWindowStart()

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()
        try await Task.sleep(for: .milliseconds(30))

        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
    }

    private func startFocusedWindowHarness(
        windowID: UInt32,
        title: String
    ) async throws -> BiometricUnlockTestHarness {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: windowID, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: title,
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 40, y: 40, width: 800, height: 600),
            scaleFactor: 2
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1],
            windows: [windowEntry]
        )
        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let advertisedID = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)
        let selectWin = try ControlMessage.focusWindow(requestID: UUID(), identity: advertisedID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectWin))
        try await waitUntilMain {
            guard let surface = harness.controller.surfaceState.activeOutcome?.surface else { return false }
            if case let .window(info) = surface { return info.identity.windowID == windowID }
            return false
        }
        return harness
    }

    @Test(
        "Second lock and unlock during active window restoration preserves window across callback orders and errors",
        arguments: [
            (false, false),
            (true, false),
            (false, true),
            (true, true)
        ]
    )
    func secondLockUnlockDuringWindowRestorationRechecksAfterRestartEnds(
        unlockBeforeInactive: Bool,
        throwStreamFailed: Bool
    ) async throws {
        let harness = try await startFocusedWindowHarness(windowID: 9202, title: "Notes2")
        defer { Task { await harness.stop() } }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        let displayStartsBefore = await harness.captureSource.startCallCount()
        let windowStartsBefore = await harness.captureSource.windowStartCallCount()
        await harness.captureSource.blockNextWindowStart(
            throwing: throwStreamFailed ? .streamFailed("interrupted") : nil
        )

        let firstUnlock = Task { @MainActor in
            harness.powerPort.setScreenLocked(false)
            await harness.controller.handleObservedScreenLockChange(false)
        }
        await harness.captureSource.awaitWindowStartEntered()

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        if unlockBeforeInactive {
            harness.powerPort.setScreenLocked(false)
            await harness.controller.handleObservedScreenLockChange(false)
            await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
            try await waitUntilMain { harness.controller.surfaceState.activeWindowStreamID == nil }
        } else {
            await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
            try await waitUntilMain { harness.controller.surfaceState.activeWindowStreamID == nil }
            harness.powerPort.setScreenLocked(false)
            await harness.controller.handleObservedScreenLockChange(false)
        }

        await harness.captureSource.releaseBlockedWindowStart()
        await firstUnlock.value

        try await waitUntilMain {
            await harness.captureSource.windowStartCallCount() == windowStartsBefore + 2
                && harness.controller.isCaptureActive
        }
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
        if case let .window(restored) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(restored.identity.windowID == 9202)
        } else {
            Issue.record("Expected focused window restored after second lock and unlock")
        }
    }

    @Test("Failed selectDisplay during unlock still sends rejection with requestID before deferred recovery")
    func failedSelectDisplayDuringUnlockSendsRejectionBeforeDeferredRecovery() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()

        let missingRequestID = UUID()
        await harness.captureSource.blockNextStopCapture()
        let selectBytes = try ControlMessage.selectDisplay(requestID: missingRequestID, displayID: 99).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectBytes))
        await harness.captureSource.awaitStopCaptureEntered()

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()

        await harness.captureSource.releaseBlockedStopCapture()

        let firstOutcome = try await harness.awaitNextSurfaceOutcome()
        try #require(firstOutcome.requestID == missingRequestID)
        #expect(firstOutcome.rejection == .displayNotFound)

        let recoveredOutcome = try await harness.awaitNextSurfaceOutcome()
        #expect(recoveredOutcome.requestID == nil)
        if case let .display(info) = recoveredOutcome.surface {
            #expect(info.displayID == 1)
        } else {
            Issue.record("Expected deferred unlock recovery to restore display 1 after rejection")
        }
        #expect(harness.controller.isCaptureActive)
    }
}

extension HostBiometricUnlockSurfaceEdgeTests {
    @Test("Explicit focusWindow user-stop publishes unavailable with requestID and skips display fallback")
    func explicitFocusWindowUserStopPublishesUnavailableWithoutFallback() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: 9301, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: "Editor",
                applicationName: "Editor",
                bundleID: "com.apple.TextEdit",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 40, y: 40, width: 800, height: 600),
            scaleFactor: 2
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1],
            windows: [windowEntry]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive }
        _ = try await harness.awaitNextSurfaceOutcome()

        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let advertisedID = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)

        let displayStartsBefore = await harness.captureSource.startCallCount()
        let focusRequestID = UUID()
        await harness.captureSource.fireUserStopDuringNextWindowStart()
        let focusBytes = try ControlMessage.focusWindow(requestID: focusRequestID, identity: advertisedID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: focusBytes))

        try await waitUntilMain {
            harness.controller.surfaceState.isCaptureSuppressedByUserStop
                && harness.controller.surfaceState.pendingSurfaceActivationTokens.isEmpty
        }

        let syncRequestID = UUID()
        let syncBytes = try ControlMessage.requestSurfaceSync(requestID: syncRequestID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: syncBytes))

        let firstOutcome = try await harness.awaitNextSurfaceOutcome()
        #expect(firstOutcome.requestID == focusRequestID)
        #expect(firstOutcome.surface == .unavailable(.captureFailed))
        #expect(firstOutcome.rejection == .captureFailed)
        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
    }

    @Test("Superseded display user-stop does not suppress or deactivate replacement session")
    func supersededDisplayUserStopDoesNotSuppressReplacementSession() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 640, height: 360, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1, display2]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive && harness.controller.activeSessionID != nil }
        let session1ID = try #require(harness.controller.activeSessionID)
        let arbiter = try #require(harness.controller.sessionArbiter)

        await harness.captureSource.blockDisplayStartWithUserStop(displayID: 2)
        let staleSelect = Task { @MainActor in
            await harness.controller.handleSelectDisplay(
                requestID: UUID(),
                displayID: 2,
                sessionID: session1ID,
                on: arbiter
            )
        }
        await harness.captureSource.awaitDisplayStartEntered()

        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID != session1ID }

        let port = try #require(harness.controller.listeningPort)
        let client2 = ClientQuicTransport(clientStaticKey: harness.clientKey)
        defer { Task { await client2.close() } }
        _ = try await client2.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let helloBytes = try ControlMessage.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await client2.sendFrame(WireFrame(channel: .control, payload: helloBytes))
        try await waitUntilMain {
            harness.controller.activeSessionID != nil
                && harness.controller.activeSessionID != session1ID
                && harness.controller.isCaptureActive
        }

        await harness.captureSource.releaseBlockedDisplayStart()
        await staleSelect.value

        #expect(harness.controller.isCaptureActive)
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop == false)

        let startsBeforeUnlock = await harness.captureSource.startCallCount()
        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        await harness.captureSource.simulateDisplayInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        try await waitUntilMain {
            await harness.captureSource.startCallCount() == startsBeforeUnlock + 1
                && harness.controller.isCaptureActive
        }
    }

    @Test(
        "Duplicate unlock reports and consecutive interruptions stay capped until a new lock cycle",
        arguments: [false, true]
    )
    func consecutiveUnlockedWindowInterruptionsStopAfterOneFollowUp(observerFirst: Bool) async throws {
        let harness = try await startFocusedWindowHarness(windowID: 9401, title: "Notes3")
        defer { Task { await harness.stop() } }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        let displayStartsBefore = await harness.captureSource.startCallCount()
        let windowStartsBefore = await harness.captureSource.windowStartCallCount()
        let epoch = harness.controller.hostingEpoch
        await harness.captureSource.blockNextWindowStart()

        let firstUnlock = Task { @MainActor in
            harness.powerPort.setScreenLocked(false)
            if observerFirst {
                await harness.controller.handleObservedScreenLockChange(false, expectedEpoch: epoch)
            } else {
                await harness.controller.handleObservedScreenLockChange(false)
            }
        }
        await harness.captureSource.awaitWindowStartEntered()

        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.surfaceState.activeWindowStreamID == nil }
        await harness.captureSource.blockNextWindowStart()
        await harness.captureSource.releaseBlockedWindowStart()

        await harness.captureSource.awaitWindowStartEntered()
        if observerFirst {
            await harness.controller.handleObservedScreenLockChange(false)
        } else {
            await harness.controller.handleObservedScreenLockChange(false, expectedEpoch: epoch)
        }
        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.surfaceState.activeWindowStreamID == nil }
        await harness.captureSource.releaseBlockedWindowStart()
        await firstUnlock.value

        #expect(await harness.captureSource.windowStartCallCount() == windowStartsBefore + 2)
        #expect(await harness.captureSource.startCallCount() == displayStartsBefore)
        #expect(harness.controller.isCaptureActive == false)

        await harness.controller.handleObservedScreenLockChange(false)
        #expect(await harness.captureSource.windowStartCallCount() == windowStartsBefore + 2)
        #expect(harness.controller.isCaptureActive == false)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        try await waitUntilMain {
            await harness.captureSource.windowStartCallCount() == windowStartsBefore + 3
                && harness.controller.isCaptureActive
        }
        if case let .window(restored) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(restored.identity.windowID == 9401)
        } else {
            Issue.record("Expected focused window restored after a new lock cycle")
        }
    }
}
