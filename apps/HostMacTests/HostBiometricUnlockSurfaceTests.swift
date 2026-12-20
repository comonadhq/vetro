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
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 800, height: 450, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: secret,
            displays: [display1, display2]
        )
        defer { Task { await harness.stop() } }

        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        let selectBytes = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectBytes))
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == 2
            }
            return false
        }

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

    @Test("Observed unlock restores focused Window surface after inactive lock stream")
    func observedUnlockRestoresFocusedWindowSurface() async throws {
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: 4242, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: "Notes",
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
            guard let activeSurface = harness.controller.surfaceState.activeOutcome?.surface else {
                return false
            }
            if case let .window(info) = activeSurface {
                return info.identity.windowID == 4242
            }
            return false
        }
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
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 800, height: 450, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1, display2]
        )
        defer { Task { await harness.stop() } }

        let selectBytes = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectBytes))
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == 2
            }
            return false
        }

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
        try await Task.sleep(for: .milliseconds(30))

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
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 800, height: 450, scaleFactor: 2)
        let windowIdentity = try WindowIdentity(windowID: 5150, ownerPID: 99, catalogRevision: 1)
        let windowEntry = try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: windowIdentity,
                title: "Vanishing",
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
            displays: [display1, display2],
            windows: [windowEntry]
        )
        defer { Task { await harness.stop() } }

        let selectBytes = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 2).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: selectBytes))
        try await waitUntilMain {
            if case let .display(info) = harness.controller.surfaceState.activeOutcome?.surface {
                return info.displayID == 2
            }
            return false
        }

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

        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1]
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
        let display1 = DisplayDescriptor(id: 1, name: "Display 1", width: 640, height: 360, scaleFactor: 2)
        let display2 = DisplayDescriptor(id: 2, name: "Display 2", width: 800, height: 450, scaleFactor: 2)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            displays: [display1, display2]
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
}
