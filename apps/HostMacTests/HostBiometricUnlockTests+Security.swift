import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import ScreenCaptureKit
import Security
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Security Boundaries")
@MainActor
struct HostBiometricUnlockSecurityTests {
    @Test("Replay, expired nonce, wrong nonce, and 3-per-60s rate limit refuse with 0 keys")
    func replayExpiryMismatchAndRateLimitBoundaries() async throws {
        let secret = "Rate-Limit-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        let expiredID = UUID()
        let expiredChallenge = try await harness.requestChallenge(requestID: expiredID)
        harness.clockBox.advance(by: 31)
        let expiredApproval = try UnlockApprovalPayload(
            requestID: expiredID,
            challengeID: expiredChallenge.challengeID,
            nonce: expiredChallenge.nonce,
            biometricOutcome: .authenticated
        )
        let expiredResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(expiredApproval))
        #expect(expiredResult == UnlockResultPayload(requestID: expiredID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        let badNonceID = UUID()
        let badNonceChallenge = try await harness.requestChallenge(requestID: badNonceID)
        var flippedNonce = badNonceChallenge.nonce
        flippedNonce[0] ^= 0xFF
        let badNonceApproval = try UnlockApprovalPayload(
            requestID: badNonceID,
            challengeID: badNonceChallenge.challengeID,
            nonce: flippedNonce,
            biometricOutcome: .authenticated
        )
        let badNonceResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(badNonceApproval))
        #expect(badNonceResult == UnlockResultPayload(requestID: badNonceID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        for _ in 0 ..< 3 {
            let attemptID = UUID()
            let challenge = try await harness.requestChallenge(requestID: attemptID)
            let approval = try UnlockApprovalPayload(
                requestID: attemptID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .failed
            )
            let result = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
            #expect(result == UnlockResultPayload(requestID: attemptID, status: .refusedBiometryFailed))
        }

        let fourthID = UUID()
        let rateLimited = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: fourthID))
        #expect(rateLimited == UnlockResultPayload(requestID: fourthID, status: .refusedRateLimited))
        #expect(harness.injector.count() == 0)

        harness.clockBox.advance(by: 60)
        let afterWindowID = UUID()
        let renewedChallenge = try await harness.requestChallenge(requestID: afterWindowID)
        #expect(renewedChallenge.requestID == afterWindowID)
    }

    @Test("View-only, untrusted Accessibility, unlocked screen, and Keychain outage refuse with 0 keys")
    func runtimeGateRefusalsTypeZeroKeys() async throws {
        let secret = "Gate-Refusal-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        await harness.controller.setViewOnly(true)
        let viewOnlyID = UUID()
        let viewOnlyResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: viewOnlyID))
        #expect(viewOnlyResult == UnlockResultPayload(requestID: viewOnlyID, status: .refusedViewOnly))
        await harness.controller.setViewOnly(false)

        harness.powerPort.setScreenLocked(false)
        let unlockedID = UUID()
        let unlockedResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: unlockedID))
        #expect(unlockedResult == UnlockResultPayload(requestID: unlockedID, status: .refusedNotLocked))
        harness.powerPort.setScreenLocked(true)

        harness.accessibilityChecker.setTrusted(false)
        let noAccessID = UUID()
        let noAccessResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: noAccessID))
        #expect(noAccessResult == UnlockResultPayload(requestID: noAccessID, status: .refusedAccessibilityDenied))
        harness.accessibilityChecker.setTrusted(true)
        await harness.controller.recheckPermissions()
        await harness.controller.setViewOnly(false)

        harness.passwordStore.setLoadError(.keychainUnavailable("login keychain locked"))
        let keychainID = UUID()
        let keychainResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: keychainID))
        #expect(keychainResult == UnlockResultPayload(requestID: keychainID, status: .failedKeychainUnavailable))
        #expect(harness.injector.count() == 0)
    }

    @Test("HostUnlockPasswordStore writes AfterFirstUnlockThisDeviceOnly when Data Protection Keychain is active")
    func passwordStoreUsesAfterFirstUnlockAttribute() throws {
        let capturedAccessibility = Mutex<String?>(nil)
        let operations = SecurityKeychainOperations(
            copyMatching: { _, _ in SecurityKeychainOperations.statusItemNotFound },
            update: { _, attributes in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusItemNotFound
            },
            add: { attributes, _ in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusSuccess
            },
            delete: { _ in SecurityKeychainOperations.statusSuccess }
        )
        let backend = SystemKeychainRecordBackend(
            useDataProtectionKeychain: true,
            environment: [:],
            processEnvironment: [:],
            operations: operations
        )
        let store = HostUnlockPasswordStore(backend: backend)
        try store.savePassword("LocalMacSecret!")
        #expect(capturedAccessibility.withLock { $0 } == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    }
}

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
