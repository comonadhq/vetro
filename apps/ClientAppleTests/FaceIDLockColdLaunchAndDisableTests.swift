import CoreMedia
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

private enum AppLockEffect: Equatable, Sendable {
    case writePreference(Bool)
    case biometricPrompt(String)
}

private final class OrderedEffectLog: Sendable {
    private let entries = Mutex<[AppLockEffect]>([])

    var effects: [AppLockEffect] { entries.withLock { $0 } }

    func record(_ effect: AppLockEffect) {
        entries.withLock { $0.append(effect) }
    }
}

private final class RecordingPreferenceBackend: ClientPreferenceBackend, @unchecked Sendable {
    private let flags: Mutex<[String: Bool]>
    private let log: OrderedEffectLog

    init(initialFlags: [String: Bool] = [:], log: OrderedEffectLog = OrderedEffectLog()) {
        flags = Mutex(initialFlags)
        self.log = log
    }

    func bool(forKey key: String) -> Bool {
        flags.withLock { $0[key] ?? false }
    }

    @discardableResult
    func set(_ value: Bool, forKey key: String) -> Bool {
        flags.withLock { $0[key] = value }
        log.record(.writePreference(value))
        return true
    }
}

private final class RecordingBiometricPort: BiometricAuthPort, Sendable {
    private struct State {
        var available = true
        var nextOutcome: BiometricAuthOutcome = .authenticated
        var queuedOutcomes: [BiometricAuthOutcome] = []
        var promptReasons: [String] = []
    }

    private let state = Mutex(State())
    private let log: OrderedEffectLog

    init(log: OrderedEffectLog = OrderedEffectLog()) {
        self.log = log
    }

    var promptCount: Int { state.withLock { $0.promptReasons.count } }
    var promptReasons: [String] { state.withLock { $0.promptReasons } }

    func setAvailable(_ available: Bool) { state.withLock { $0.available = available } }
    func setNextOutcome(_ outcome: BiometricAuthOutcome) { state.withLock { $0.nextOutcome = outcome } }
    func setQueuedOutcomes(_ outcomes: [BiometricAuthOutcome]) { state.withLock { $0.queuedOutcomes = outcomes } }
    func canEvaluateBiometrics() -> Bool { state.withLock { $0.available } }

    func authenticate(reason: String) async -> BiometricAuthOutcome {
        let outcome = state.withLock { current -> BiometricAuthOutcome in
            current.promptReasons.append(reason)
            if !current.queuedOutcomes.isEmpty {
                return current.queuedOutcomes.removeFirst()
            }
            return current.nextOutcome
        }
        log.record(.biometricPrompt(reason))
        return outcome
    }
}

private final class BoundedAuthGate: Sendable {
    private struct State {
        var started = false
        var startWaiter: CheckedContinuation<Bool, Never>?
        var outcomeWaiter: CheckedContinuation<BiometricAuthOutcome, Never>?
        var pendingOutcome: BiometricAuthOutcome?
        var timedOutStart = false
    }

    private let state = Mutex(State())

    func beginPrompt() async -> BiometricAuthOutcome {
        let startWaiter = state.withLock { current -> CheckedContinuation<Bool, Never>? in
            current.started = true
            let pending = current.startWaiter
            current.startWaiter = nil
            return pending
        }
        startWaiter?.resume(returning: true)
        return await withCheckedContinuation { continuation in
            let immediate = state.withLock { current -> BiometricAuthOutcome? in
                if let queued = current.pendingOutcome {
                    current.pendingOutcome = nil
                    return queued
                }
                current.outcomeWaiter = continuation
                return nil
            }
            if let immediate { continuation.resume(returning: immediate) }
        }
    }

    func waitForStart(timeout: Duration = .seconds(1)) async -> Bool {
        let timer = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            let pending = self.state.withLock { current -> CheckedContinuation<Bool, Never>? in
                if let waiter = current.startWaiter {
                    current.startWaiter = nil
                    return waiter
                }
                if !current.started { current.timedOutStart = true }
                return nil
            }
            pending?.resume(returning: false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            let immediate: Bool? = state.withLock { current in
                if current.started {
                    current.started = false
                    return true
                }
                if current.timedOutStart {
                    current.timedOutStart = false
                    return false
                }
                current.startWaiter = continuation
                return nil
            }
            if let immediate { continuation.resume(returning: immediate) }
        }
    }

    func resolve(with outcome: BiometricAuthOutcome) {
        let waiter = state.withLock { current -> CheckedContinuation<BiometricAuthOutcome, Never>? in
            if let pending = current.outcomeWaiter {
                current.outcomeWaiter = nil
                return pending
            }
            current.pendingOutcome = outcome
            return nil
        }
        waiter?.resume(returning: outcome)
    }
}

private final class GatedDisableBiometricPort: BiometricAuthPort, Sendable {
    private let gate = BoundedAuthGate()
    private let promptCounter = Mutex(0)

    var promptCount: Int { promptCounter.withLock { $0 } }
    func canEvaluateBiometrics() -> Bool { true }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        promptCounter.withLock { $0 += 1 }
        return await gate.beginPrompt()
    }

    func waitForPromptStart() async -> Bool { await gate.waitForStart() }
    func resolve(with outcome: BiometricAuthOutcome) { gate.resolve(with: outcome) }
}

@MainActor
private final class ColdLaunchDisplaySink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    private(set) var enqueuedCount = 0

    func enqueue(_: ReadyVideoSample) { enqueuedCount += 1 }
    func flushAndReset() {}
    func flushAndRemoveDisplayedImage() {}
}

@MainActor
@Suite("Client App Lock Cold Launch and Biometric Disable", .timeLimit(.minutes(1)))
struct FaceIDLockColdLaunchAndDisableTests {
    @Test("A cold launch with App Lock on starts locked [control:client-applock-cold-launch]")
    func coldLaunchWithPersistedLockStartsLocked() async throws {
        let preferences = RecordingPreferenceBackend(initialFlags: [FaceIDLockController.preferenceKey: true])
        let port = RecordingBiometricPort()
        port.setNextOutcome(.cancelled)
        let controller = FaceIDLockController(authPort: port, preferences: preferences)
        #expect(controller.isLockEnabled && controller.isLocked)
        #expect(controller.shouldBlockVideoFrames)

        let sink = ColdLaunchDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let store = makeConnectedStore(renderer: renderer, lockController: controller)
        await store.handleScenePhaseChange(.active)
        #expect(controller.isLocked && controller.shouldBlockVideoFrames)

        let keyframe = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 0 && sink.enqueuedCount == 0 && controller.blockedFrameCount == 1)

        #expect(await store.setPrivacy(PrivacyLevel.relaxed.choice) == false)
        #expect(port.promptCount == 0 && controller.isLockEnabled && preferences
            .bool(forKey: FaceIDLockController.preferenceKey))

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "the check that starts by itself") {
                port.promptCount == 1 && !controller.isAuthenticating
            }
            #expect(controller.isLocked && !controller.canUnlockByItself)
        }

        #expect(await store.unlockWithFaceID() == false)
        #expect(port.promptCount == 2 && controller.isLocked)

        port.setNextOutcome(.authenticated)
        #expect(await store.unlockWithFaceID() == true)
        #expect(port.promptCount == 3 && !controller.isLocked)

        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 1 && sink.enqueuedCount == 1)
    }

    @Test("App Lock goes off only after a fresh check [control:client-applock-disable-biometry]")
    func turningAppLockOffNeedsAFreshCheck() async {
        let preferences = RecordingPreferenceBackend(initialFlags: [FaceIDLockController.preferenceKey: true])
        let port = RecordingBiometricPort()
        let controller = FaceIDLockController(authPort: port, preferences: preferences)
        let store = makeConnectedStore(
            renderer: HardwareVideoRenderer(sink: ColdLaunchDisplaySink()),
            lockController: controller
        )
        let relaxed = PrivacyLevel.relaxed.choice
        #expect(await controller.unlockSession() == true)
        #expect(port.promptCount == 1 && !controller.isLocked)

        port.setNextOutcome(.cancelled)
        #expect(await store.setPrivacy(relaxed) == false)
        #expect(port.promptCount == 2 && controller.lastAuthOutcome == .cancelled)
        #expect(controller.isLockEnabled && preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setNextOutcome(.failed("Biometry did not match."))
        #expect(await store.setPrivacy(relaxed) == false)
        #expect(port.promptCount == 3 && controller.lastAuthOutcome == .failed("Biometry did not match."))
        #expect(controller.isLockEnabled && preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setAvailable(false)
        #expect(await store.setPrivacy(relaxed) == false)
        #expect(port.promptCount == 3 && controller.isLockEnabled)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setAvailable(true)
        port.setNextOutcome(.authenticated)
        #expect(await store.setPrivacy(relaxed) == true)
        #expect(port.promptCount == 4)
        #expect(port.promptReasons.last == String(localized: "Change the Privacy setting"))
        #expect(!controller.isLockEnabled && !controller.isLocked)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey) == false)
        #expect(store.privacyChoice.level == .relaxed)
    }

    @Test(
        "A check for the setting survives an interruption, not a move away [control:client-applock-disable-lifecycle]"
    )
    func turnOffAgainstTheScene() async throws {
        try await verifyTheChangeWaitsForTheScreen()
        try await verifyBackgroundDuringTheCheckKeepsAppLock()
        try await verifyBackgroundAfterTheCheckKeepsAppLock()
        try await verifyASecondInterruptionKeepsTheCheck()
        try await verifyACancelledCheckKeepsAppLock()
        try await verifyTheChangeAfterTheCheckPlaysOn()
    }

    @Test(
        "A cancelled turn-off keeps App Lock on, prompts in order and writes nothing [control:client-applock-laws]"
    )
    func cancelledTurnOffAfterUnlockKeepsAppLockOn() async {
        let log = OrderedEffectLog()
        let preferences = RecordingPreferenceBackend(
            initialFlags: [FaceIDLockController.preferenceKey: true],
            log: log
        )
        let port = RecordingBiometricPort(log: log)
        port.setQueuedOutcomes([.authenticated, .cancelled])
        let controller = FaceIDLockController(authPort: port, preferences: preferences)
        let store = makeConnectedStore(
            renderer: HardwareVideoRenderer(sink: ColdLaunchDisplaySink()),
            lockController: controller
        )

        #expect(await controller.unlockSession() == true)
        #expect(await store.setPrivacy(PrivacyLevel.relaxed.choice) == false)
        #expect(controller.isLockEnabled && !controller.isLocked)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey))
        #expect(log.effects == [
            .biometricPrompt(String(localized: "Unlock Vetro")),
            .biometricPrompt(String(localized: "Change the Privacy setting"))
        ])
    }
}

@MainActor
private struct GatedDisableHarness {
    let prefs: RecordingPreferenceBackend
    let port: GatedDisableBiometricPort
    let controller: FaceIDLockController
    let sink: ColdLaunchDisplaySink
    let renderer: HardwareVideoRenderer
    let store: WorkspaceStore
}

private extension FaceIDLockColdLaunchAndDisableTests {
    func makeGatedDisableHarness() -> GatedDisableHarness {
        let prefs = RecordingPreferenceBackend()
        let port = GatedDisableBiometricPort()
        let controller = FaceIDLockController(authPort: port, preferences: prefs)
        let sink = ColdLaunchDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let store = makeConnectedStore(renderer: renderer, lockController: controller)
        #expect(controller.enableLock())
        return GatedDisableHarness(
            prefs: prefs,
            port: port,
            controller: controller,
            sink: sink,
            renderer: renderer,
            store: store
        )
    }

    func verifyTheChangeWaitsForTheScreen() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        #expect(!rig.controller.isLocked && !rig.store.privacyCoverCoordinator.hasInstalledCover)

        rig.port.resolve(with: .authenticated)
        try await Task.sleep(for: .milliseconds(60))
        #expect(rig.controller.isLockEnabled && rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))

        await rig.store.handleScenePhaseChange(.active)
        #expect(await change.value == true)
        #expect(!rig.controller.isLockEnabled && !rig.controller.isLocked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey) == false)
    }

    func verifyBackgroundDuringTheCheckKeepsAppLock() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.background)
        rig.port.resolve(with: .authenticated)
        #expect(await change.value == false)

        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyBackgroundAfterTheCheckKeepsAppLock() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .authenticated)

        await rig.store.handleScenePhaseChange(.background)
        #expect(await change.value == false)
        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyASecondInterruptionKeepsTheCheck() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.active)
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .authenticated)

        await rig.store.handleScenePhaseChange(.active)
        #expect(await change.value == true)
        #expect(!rig.controller.isLockEnabled && !rig.controller.isLocked)
    }

    func verifyACancelledCheckKeepsAppLock() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .cancelled)
        #expect(await change.value == false)

        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && !rig.controller.isLocked)
        #expect(rig.controller.lastAuthOutcome == .cancelled)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyTheChangeAfterTheCheckPlaysOn() async throws {
        let rig = makeGatedDisableHarness()
        let change = Task { @MainActor in await rig.store.setPrivacy(PrivacyLevel.relaxed.choice) }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.active)
        #expect(!rig.controller.isLocked && rig.controller.isLockEnabled)

        rig.port.resolve(with: .authenticated)
        #expect(await change.value == true)
        #expect(!rig.controller.isLockEnabled && !rig.controller.isLocked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey) == false)

        let keyframe = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        rig.store.renderVideoPacket(keyframe)
        #expect(rig.renderer.renderedFrameCount == 1 && rig.sink.enqueuedCount == 1)
    }

    func makeConnectedStore(
        renderer: HardwareVideoRenderer,
        lockController: FaceIDLockController
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: renderer,
            faceIDLockController: lockController,
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)
        return store
    }
}
