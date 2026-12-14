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

    func set(_ value: Bool, forKey key: String) {
        flags.withLock { $0[key] = value }
        log.record(.writePreference(value))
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

    func enqueue(_: CMSampleBuffer) { enqueuedCount += 1 }
    func flushAndReset() {}
    func flushAndRemoveDisplayedImage() {}
}

@MainActor
@Suite("Client App Lock Cold Launch and Biometric Disable", .timeLimit(.minutes(1)))
struct FaceIDLockColdLaunchAndDisableTests {
    @Test("Cold launch with persisted App Lock starts locked and privacy-blanked [control:client-applock-cold-launch]")
    func coldLaunchWithPersistedLockStartsLockedAndPrivacyBlanked() async throws {
        let preferences = RecordingPreferenceBackend(initialFlags: [FaceIDLockController.preferenceKey: true])
        let port = RecordingBiometricPort()
        port.setNextOutcome(.cancelled)
        let controller = FaceIDLockController(authPort: port, preferences: preferences)
        #expect(controller.isLockEnabled && controller.isLocked && controller.isPrivacyBlanked)
        #expect(controller.shouldBlockVideoFrames)

        let sink = ColdLaunchDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let store = makeConnectedStore(renderer: renderer, lockController: controller)
        await store.handleScenePhaseChange(.active)
        #expect(controller.isLocked && controller.isPrivacyBlanked && controller.shouldBlockVideoFrames)

        let keyframe = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 0 && sink.enqueuedCount == 0 && controller.blockedFrameCount == 1)

        #expect(await store.disableAppLockWithFaceID() == false)
        #expect(port.promptCount == 0 && controller.isLockEnabled && preferences
            .bool(forKey: FaceIDLockController.preferenceKey))

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            #expect(store.faceIDLockController.shouldBlockVideoFrames)
        }

        #expect(await store.unlockWithFaceID() == false)
        #expect(port.promptCount == 1 && controller.isLocked && controller.isPrivacyBlanked)

        port.setNextOutcome(.authenticated)
        #expect(await store.unlockWithFaceID() == true)
        #expect(port.promptCount == 2 && !controller.isLocked && !controller.isPrivacyBlanked)

        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 1 && sink.enqueuedCount == 1)
    }

    @Test("Disabling App Lock requires a fresh biometric check [control:client-applock-disable-biometry]")
    func disablingAppLockRequiresFreshBiometricCheck() async {
        let preferences = RecordingPreferenceBackend(initialFlags: [FaceIDLockController.preferenceKey: true])
        let port = RecordingBiometricPort()
        let controller = FaceIDLockController(authPort: port, preferences: preferences)
        #expect(await controller.unlockSession() == true)
        #expect(port.promptCount == 1 && !controller.isLocked)

        port.setNextOutcome(.cancelled)
        #expect(await controller.disableLock() == false)
        #expect(port.promptCount == 2 && controller.lastAuthOutcome == .cancelled)
        #expect(controller.isLockEnabled && preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setNextOutcome(.failed("Biometry did not match."))
        #expect(await controller.disableLock() == false)
        #expect(port.promptCount == 3 && controller.lastAuthOutcome == .failed("Biometry did not match."))
        #expect(controller.isLockEnabled && preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setAvailable(false)
        #expect(await controller.disableLock() == false)
        #expect(port.promptCount == 3 && controller.isLockEnabled)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey))

        port.setAvailable(true)
        port.setNextOutcome(.authenticated)
        #expect(await controller.disableLock() == true)
        #expect(port.promptCount == 4)
        #expect(port.promptReasons.last == String(localized: "Turn off App Lock"))
        #expect(!controller.isLockEnabled && !controller.isLocked && !controller.isPrivacyBlanked)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey) == false)
    }

    @Test("In-flight disableLock respects scene races and cancel [control:client-applock-disable-lifecycle]")
    func disableLockLifecycleRaces() async throws {
        try await verifyPromptInactivityCommitsDisableOnActive()
        try await verifyBackgroundDuringDisablePromptRejectsDisable()
        try await verifyBackgroundBeforeActiveCancelsDeferredDisable()
        try await verifySecondDeactivationDuringAuthInvalidatesDisable()
        try await verifyCancelDuringPromptKeepsAppLockedAndEnabled()
        try await verifyActiveBeforeDisableResolutionClearsLockAndResumesVideo()
    }

    @Test("App Lock transition steps obey monad identity and associativity laws [control:client-applock-laws]")
    func appLockStepsObeyIdentityAndAssociativityLaws() async {
        let unit = AppLockStep { _ in .success(true) }
        let unlockStep = AppLockStep { controller in
            await controller.unlockSession() ? .success(true) : .failure(.rejected("unlock"))
        }
        let disableStep = AppLockStep { controller in
            await controller.disableLock() ? .success(true) : .failure(.rejected("disable"))
        }
        let reenableStep = AppLockStep { controller in
            controller.enableLock() ? .success(true) : .failure(.rejected("enable"))
        }
        let scenarios: [[BiometricAuthOutcome]] = [
            [.authenticated, .authenticated],
            [.authenticated, .cancelled],
            [.cancelled, .authenticated]
        ]
        for outcomes in scenarios {
            let direct = await runAppLockStep(unlockStep, outcomes: outcomes)
            #expect(await runAppLockStep(bindAppLockSteps(unit, unlockStep), outcomes: outcomes) == direct)
            #expect(await runAppLockStep(bindAppLockSteps(unlockStep, unit), outcomes: outcomes) == direct)

            let leftGrouped = bindAppLockSteps(bindAppLockSteps(unlockStep, disableStep), reenableStep)
            let rightGrouped = bindAppLockSteps(unlockStep, bindAppLockSteps(disableStep, reenableStep))
            let leftOutcome = await runAppLockStep(leftGrouped, outcomes: outcomes)
            let rightOutcome = await runAppLockStep(rightGrouped, outcomes: outcomes)
            #expect(leftOutcome == rightOutcome)
        }
        let midFail = await runAppLockStep(
            bindAppLockSteps(bindAppLockSteps(unlockStep, disableStep), reenableStep),
            outcomes: [.authenticated, .cancelled]
        )
        #expect(midFail.result == .failure(.rejected("disable")))
        #expect(midFail.enabled && !midFail.locked && midFail.persisted)
        #expect(midFail.effects == [
            .biometricPrompt(String(localized: "Unlock Vetro session")),
            .biometricPrompt(String(localized: "Turn off App Lock"))
        ])
    }
}

private enum AppLockStepError: Error, Equatable, Sendable {
    case rejected(String)
}

private struct AppLockStep: Sendable {
    let run: @MainActor @Sendable (FaceIDLockController) async -> Result<Bool, AppLockStepError>
}

private struct AppLockRunOutcome: Equatable, Sendable {
    let result: Result<Bool, AppLockStepError>
    let enabled: Bool
    let locked: Bool
    let blanked: Bool
    let persisted: Bool
    let effects: [AppLockEffect]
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
    func bindAppLockSteps(_ first: AppLockStep, _ second: AppLockStep) -> AppLockStep {
        AppLockStep { controller in
            switch await first.run(controller) {
            case .success: await second.run(controller)
            case let .failure(error): .failure(error)
            }
        }
    }

    func runAppLockStep(_ step: AppLockStep, outcomes: [BiometricAuthOutcome]) async -> AppLockRunOutcome {
        let log = OrderedEffectLog()
        let prefs = RecordingPreferenceBackend(initialFlags: [FaceIDLockController.preferenceKey: true], log: log)
        let port = RecordingBiometricPort(log: log)
        port.setQueuedOutcomes(outcomes)
        let controller = FaceIDLockController(authPort: port, preferences: prefs)
        let result = await step.run(controller)
        return AppLockRunOutcome(
            result: result,
            enabled: controller.isLockEnabled,
            locked: controller.isLocked,
            blanked: controller.isPrivacyBlanked,
            persisted: prefs.bool(forKey: FaceIDLockController.preferenceKey),
            effects: log.effects
        )
    }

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

    func verifyPromptInactivityCommitsDisableOnActive() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        #expect(rig.controller.isLocked && rig.controller.isPrivacyBlanked && rig.controller.isLockEnabled)

        rig.port.resolve(with: .authenticated)
        #expect(await disableTask.value == false)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))

        await rig.store.handleScenePhaseChange(.active)
        #expect(!rig.controller.isLockEnabled && !rig.controller.isLocked && !rig.controller.isPrivacyBlanked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey) == false)
    }

    func verifyBackgroundDuringDisablePromptRejectsDisable() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.background)
        rig.port.resolve(with: .authenticated)
        #expect(await disableTask.value == false)

        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked && rig.controller.isPrivacyBlanked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyBackgroundBeforeActiveCancelsDeferredDisable() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .authenticated)
        #expect(await disableTask.value == false)

        await rig.store.handleScenePhaseChange(.background)
        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked && rig.controller.isPrivacyBlanked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifySecondDeactivationDuringAuthInvalidatesDisable() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.active)
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .authenticated)
        #expect(await disableTask.value == false)

        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked && rig.controller.isPrivacyBlanked)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyCancelDuringPromptKeepsAppLockedAndEnabled() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        rig.port.resolve(with: .cancelled)
        #expect(await disableTask.value == false)

        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLockEnabled && rig.controller.isLocked && rig.controller.isPrivacyBlanked)
        #expect(rig.controller.lastAuthOutcome == .cancelled)
        #expect(rig.prefs.bool(forKey: FaceIDLockController.preferenceKey))
    }

    func verifyActiveBeforeDisableResolutionClearsLockAndResumesVideo() async throws {
        let rig = makeGatedDisableHarness()
        let disableTask = Task { @MainActor in await rig.store.disableAppLockWithFaceID() }
        #expect(await rig.port.waitForPromptStart())
        await rig.store.handleScenePhaseChange(.inactive)
        await rig.store.handleScenePhaseChange(.active)
        #expect(rig.controller.isLocked && rig.controller.isPrivacyBlanked && rig.controller.isLockEnabled)

        rig.port.resolve(with: .authenticated)
        #expect(await disableTask.value == true)
        #expect(!rig.controller.isLockEnabled && !rig.controller.isLocked && !rig.controller.isPrivacyBlanked)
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
