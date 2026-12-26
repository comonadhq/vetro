import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import ScreenCaptureKit
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Surface Restoration")
@MainActor
struct HostBiometricUnlockSurfaceTests {
    @Test("Remote and observed unlock preserve Display 2 and restart after inactive display stream")
    func unlockPreservesSecondDisplayAndRestartsAfterInactiveStream() async throws {
        let secret = "Display2-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: secret,
            displays: [Self.display1, Self.display2]
        )
        defer { Task { await harness.stop() } }

        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()
        try await selectDisplayAndWait(2, on: harness)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        let startsBeforeActiveUnlock = await harness.captureSource.startCallCount()

        let requestID = UUID()
        let challenge = try await harness.requestChallenge(requestID: requestID)
        let approval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let outcome = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
        #expect(outcome == UnlockResultPayload(requestID: requestID, status: .unlocked))
        _ = try await harness.awaitLockState()
        #expect(await harness.captureSource.startCallCount() == startsBeforeActiveUnlock)
        if case let .display(activeAfterRemote) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(activeAfterRemote.displayID == 2)
        } else {
            Issue.record("Expected Display 2 after remote unlock")
        }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        await harness.captureSource.simulateDisplayInactive()
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()
        #expect(harness.controller.isCaptureActive == true)
        #expect(await harness.captureSource.startCallCount() == startsBeforeActiveUnlock + 1)
        if case let .display(activeAfterObserved) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(activeAfterObserved.displayID == 2)
        } else {
            Issue.record("Expected Display 2 after observed unlock restart")
        }
    }

    @Test("An unlock in an open Session holds the display again [control:power-unlock-hold]")
    func unlockHoldsTheDisplayAgain() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1]
        )
        defer { Task { await harness.stop() } }
        let controller = harness.controller
        let session = try #require(controller.activeSessionID)
        try await waitUntilMain { controller.sessionHold.hasDisplayHold(for: session) }

        try await harness.send(.lockMac(requestID: UUID()))
        let result = try await harness.awaitMessage { message in
            if case let .powerActionResult(result) = message { result } else { nil }
        }
        #expect(result.status == .done)
        await controller.handleObservedScreenLockChange(true)
        #expect(!controller.sessionHold.hasDisplayHold(for: session))

        harness.powerPort.setScreenLocked(false)
        await controller.handleObservedScreenLockChange(false)
        #expect(controller.isCaptureActive)
        #expect(controller.sessionHold.hasDisplayHold(for: session))
    }

    @Test("Observed unlock restores focused Window surface after inactive lock stream")
    func observedUnlockRestoresFocusedWindowSurface() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1],
            windows: [makeWindowEntry(windowID: 4242, title: "Notes")]
        )
        defer { Task { await harness.stop() } }

        try await focusAndWait(firstAdvertisedWindow(on: harness), on: harness)
        let windowStartsBeforeLock = await harness.captureSource.windowStartCallCount()

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        await harness.captureSource.simulateWindowInactive()
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()
        #expect(harness.controller.isCaptureActive == true)
        #expect(await harness.captureSource.windowStartCallCount() == windowStartsBeforeLock + 1)
        let activeAfterUnlock = harness.controller.surfaceState.activeOutcome?.surface
        if case let .window(restoredWindow) = activeAfterUnlock {
            #expect(restoredWindow.identity.windowID == 4242)
        } else {
            Issue.record("Expected focused window surface restored after unlock")
        }
    }

    @Test("Unlock while stopCapture waits and late inactive callback after unlock both restart Display 2")
    func unlockDuringStopCaptureAndLateInactiveBothRestartDisplay() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1, Self.display2]
        )
        defer { Task { await harness.stop() } }
        try await selectDisplayAndWait(2, on: harness)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        let startsBeforeInactive = await harness.captureSource.startCallCount()

        await harness.captureSource.blockNextStopCapture()
        await harness.captureSource.simulateDisplayInactive()
        await harness.captureSource.awaitStopCaptureEntered()

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()

        await harness.captureSource.releaseBlockedStopCapture()
        try await waitUntilMain {
            await harness.captureSource.startCallCount() == startsBeforeInactive + 1
                && harness.controller.isCaptureActive
        }

        #expect(harness.controller.isCaptureActive == true)
        #expect(await harness.captureSource.startCallCount() == startsBeforeInactive + 1)
        if case let .display(activeAfterRace) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(activeAfterRace.displayID == 2)
        } else {
            Issue.record("Expected Display 2 after unlock during blocked stopCapture")
        }

        let startsBeforeLateInactive = await harness.captureSource.startCallCount()
        await harness.captureSource.simulateDisplayInactive()
        try await waitUntilMain {
            await harness.captureSource.startCallCount() == startsBeforeLateInactive + 1
                && harness.controller.isCaptureActive
        }
        if case let .display(activeAfterLate) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(activeAfterLate.displayID == 2)
        } else {
            Issue.record("Expected Display 2 after late inactive callback on unlocked screen")
        }
    }

    @Test("Failed focusWindow preserves activeDisplayStreamID so lock inactivity still restarts Display 2")
    func failedFocusWindowPreservesDisplayStreamIDForUnlockRestart() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1, Self.display2],
            windows: [makeWindowEntry(windowID: 5150, title: "Vanishing")]
        )
        defer { Task { await harness.stop() } }
        try await selectDisplayAndWait(2, on: harness)

        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        let advertisedID = try #require(harness.controller.surfaceState.advertisedWindows.keys.first)

        await harness.captureSource.setWindows([])
        let focusReq = try ControlMessage.focusWindow(requestID: UUID(), identity: advertisedID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: focusReq))
        try await waitUntilMain { harness.controller.surfaceState.advertisedWindows.isEmpty }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        let startsBeforeInactive = await harness.captureSource.startCallCount()

        await harness.captureSource.simulateDisplayInactive()
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()
        #expect(harness.controller.isCaptureActive == true)
        #expect(await harness.captureSource.startCallCount() == startsBeforeInactive + 1)
        if case let .display(activeAfterUnlock) = harness.controller.surfaceState.activeOutcome?.surface {
            #expect(activeAfterUnlock.displayID == 2)
        } else {
            Issue.record("Expected Display 2 after failed focusWindow and unlock")
        }
    }

    @Test("User-stopped sharing skips immediate and later unlock capture recovery")
    func userStoppedSharingSkipsImmediateAndLaterUnlockRecovery() async throws {
        let userStoppedError = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userStopped.rawValue)
        let userDeclinedError = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
        let systemStoppedError = NSError(domain: SCStreamErrorDomain, code: SCStreamError.systemStoppedStream.rawValue)
        #expect(DisplayStreamInactiveReason.from(streamError: userStoppedError) == .userStopped)
        #expect(DisplayStreamInactiveReason.from(streamError: userDeclinedError) == .userStopped)
        #expect(DisplayStreamInactiveReason.from(streamError: systemStoppedError) == .systemInactive)

        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive }

        let startsBeforeStop = await harness.captureSource.startCallCount()
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        try await Task.sleep(for: .milliseconds(30))
        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == startsBeforeStop)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()

        #expect(harness.controller.isCaptureActive == false)
        #expect(await harness.captureSource.startCallCount() == startsBeforeStop)
    }

    @Test("Unlock while previous display stops preserves pending Display 2 selection")
    func unlockWhilePreviousDisplayStopsPreservesDisplaySelection() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1, Self.display2]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == 1 && harness.controller.isCaptureActive
            }
            return false
        }

        await harness.captureSource.blockNextStopCapture()
        let selectBytes = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectBytes))
        await harness.captureSource.awaitStopCaptureEntered()

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        _ = try await harness.awaitLockState()

        await harness.captureSource.releaseBlockedStopCapture()
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == 2 && harness.controller.isCaptureActive
            }
            return false
        }
    }
}

extension HostBiometricUnlockSurfaceTests {
    @Test("Superseded blocked initial hello user-stop does not overwrite replacement session")
    func supersededInitialHelloUserStopDoesNotOverwriteReplacementSession() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1],
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.activeSessionID != nil }
        let session1ID = try #require(harness.controller.activeSessionID)
        let arbiter = try #require(harness.controller.sessionArbiter)

        await harness.captureSource.blockDisplayStartWithUserStop(displayID: 1)
        let hello = HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        let staleHello = Task { @MainActor in
            await harness.controller.handleHello(hello, sessionID: session1ID, on: arbiter)
        }
        await harness.captureSource.awaitDisplayStartEntered()

        await harness.client.close()
        try await waitUntilMain { harness.controller.activeSessionID != session1ID }

        let port = try #require(harness.controller.listeningPort)
        let client2 = ClientQuicTransport(clientStaticKey: harness.clientKey)
        defer { Task { await client2.close() } }
        _ = try await client2.connect(host: "127.0.0.1", port: port, hostPublicKey: harness.hostPublicKey)
        let helloBytes = try ControlMessage.hello(hello).encode()
        try await client2.sendFrame(WireFrame(channel: .control, payload: helloBytes))
        try await waitUntilMain {
            harness.controller.activeSessionID != nil
                && harness.controller.activeSessionID != session1ID
                && harness.controller.isCaptureActive
        }

        await harness.captureSource.releaseBlockedDisplayStart()
        await staleHello.value

        let syncID = UUID()
        let syncBytes = try ControlMessage.requestSurfaceSync(requestID: syncID).encode()
        try await client2.sendFrame(WireFrame(channel: .control, payload: syncBytes))
        var synced: SurfaceOutcome?
        for _ in 0 ..< 16 {
            let frame = try await client2.receiveFrame()
            if frame.channel == .control,
               case let .surfaceChanged(outcome) = try ControlMessage.decode(frame.payload),
               outcome.requestID == syncID {
                synced = outcome
                break
            }
        }
        #expect(harness.controller.isCaptureActive)
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop == false)
        if case let .display(info) = synced?.surface {
            #expect(info.displayID == 1)
        } else {
            Issue.record("Expected replacement session surface to remain Display 1")
        }
    }

    @Test("Delayed unlock report while relocked does not skip recovery on the next unlock")
    func delayedUnlockReportWhileRelockedDoesNotPreventNextUnlockRecovery() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        _ = try await harness.awaitLockState()

        await harness.controller.handleObservedScreenLockChange(false)
        #expect(harness.controller.biometricUnlock.isScreenLocked)

        await harness.captureSource.simulateDisplayInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        let startsBeforeUnlock = await harness.captureSource.startCallCount()
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)

        try await waitUntilMain {
            await harness.captureSource.startCallCount() == startsBeforeUnlock + 1
                && harness.controller.isCaptureActive
        }
        await harness.controller.handleObservedScreenLockChange(false)
        #expect(await harness.captureSource.startCallCount() == startsBeforeUnlock + 1)
    }

    @Test("Explicit display or window restart after user-stop restores unlock recovery")
    func explicitSurfaceRestartClearsUserStopSuppression() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [Self.display1, Self.display2],
            windows: [makeWindowEntry(windowID: 7373, title: "Editor")]
        )
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.isCaptureActive }

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop)

        try await selectDisplayAndWait(2, on: harness)
        #expect(harness.controller.isCaptureActive)
        #expect(!harness.controller.surfaceState.isCaptureSuppressedByUserStop)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        await harness.captureSource.simulateDisplayInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        let displayStarts = await harness.captureSource.startCallCount()
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        try await waitUntilMain {
            await harness.captureSource.startCallCount() == displayStarts + 1 && harness.controller.isCaptureActive
        }

        let editor = try await firstAdvertisedWindow(on: harness)
        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        #expect(harness.controller.surfaceState.isCaptureSuppressedByUserStop)

        try await focusAndWait(editor, on: harness)
        #expect(harness.controller.isCaptureActive)
        #expect(!harness.controller.surfaceState.isCaptureSuppressedByUserStop)

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        await harness.captureSource.simulateWindowInactive(reason: .systemInactive)
        try await waitUntilMain { harness.controller.isCaptureActive == false }
        let windowStarts = await harness.captureSource.windowStartCallCount()
        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        try await waitUntilMain {
            await harness.captureSource.windowStartCallCount() == windowStarts + 1 && harness.controller.isCaptureActive
        }
    }
}

private extension HostBiometricUnlockSurfaceTests {
    static let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
    static let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 800, height: 450, scaleFactor: 2)

    func makeWindowEntry(windowID: UInt32, title: String) throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: windowID, ownerPID: 99, catalogRevision: 1),
                title: title,
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 40, y: 40, width: 800, height: 600),
            scaleFactor: 2
        )
    }

    func selectDisplayAndWait(_ displayID: UInt32, on harness: BiometricUnlockTestHarness) async throws {
        let bytes = try ControlMessage.selectDisplay(requestID: UUID(), displayID: displayID).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: bytes))
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == displayID && harness.controller.isCaptureActive
            }
            return false
        }
    }

    func firstAdvertisedWindow(on harness: BiometricUnlockTestHarness) async throws -> WindowIdentity {
        let listReq = try ControlMessage.listWindows(requestID: UUID()).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: listReq))
        try await waitUntilMain { !harness.controller.surfaceState.advertisedWindows.isEmpty }
        return try #require(harness.controller.surfaceState.advertisedWindows.keys.first)
    }

    func focusAndWait(_ window: WindowIdentity, on harness: BiometricUnlockTestHarness) async throws {
        let focusReq = try ControlMessage.focusWindow(requestID: UUID(), identity: window).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: focusReq))
        try await waitUntilMain {
            if case let .window(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.identity.windowID == window.windowID && harness.controller.isCaptureActive
            }
            return false
        }
    }
}
