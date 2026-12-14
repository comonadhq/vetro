import AVFoundation
import CoreGraphics
import CoreMedia
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

private final class StubBiometricAuthPort: BiometricAuthPort, Sendable {
    private struct State {
        var available = true
        var nextOutcome: BiometricAuthOutcome = .authenticated
        var promptCount = 0
    }

    private let state = Mutex(State())

    var promptCount: Int {
        state.withLock { $0.promptCount }
    }

    func setNextOutcome(_ outcome: BiometricAuthOutcome) {
        state.withLock { $0.nextOutcome = outcome }
    }

    func setAvailable(_ available: Bool) {
        state.withLock { $0.available = available }
    }

    func canEvaluateBiometrics() -> Bool {
        state.withLock { $0.available }
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        state.withLock { current in
            current.promptCount += 1
            return current.nextOutcome
        }
    }
}

private actor GatedBiometricAuthPort: BiometricAuthPort {
    private var promptStarted = false
    private var promptStartedWaiter: CheckedContinuation<Void, Never>?
    private var pendingAuthContinuation: CheckedContinuation<BiometricAuthOutcome, Never>?

    nonisolated func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        promptStarted = true
        promptStartedWaiter?.resume()
        promptStartedWaiter = nil
        return await withCheckedContinuation { continuation in
            pendingAuthContinuation = continuation
        }
    }

    func waitUntilPromptStarted() async {
        if promptStarted {
            promptStarted = false
            return
        }
        await withCheckedContinuation { continuation in
            promptStartedWaiter = continuation
        }
        promptStarted = false
    }

    func resolvePrompt(with outcome: BiometricAuthOutcome) {
        pendingAuthContinuation?.resume(returning: outcome)
        pendingAuthContinuation = nil
    }
}

@MainActor
private final class TrackingDisplaySink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    private(set) var enqueuedCount = 0
    private(set) var flushCount = 0

    func enqueue(_: CMSampleBuffer) {
        enqueuedCount += 1
        isReadyForDisplay = true
        onReadyForDisplayChanged?(true)
    }

    func flushAndReset() {
        flushCount += 1
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        flushCount += 1
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }
}

@MainActor
@Suite("Face ID Snapshot Blanking and Cancelled Unlock Frame Gate", .timeLimit(.minutes(1)))
struct FaceIDLockTests {
    @Test(
        "Face ID lock blanks video before snapshot and blocks frames on cancel [control:client-faceid-blanking]"
    )
    func faceIDLockBlanksBeforeSnapshotAndBlocksFramesOnCancel() async throws {
        let sink = TrackingDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let biometricPort = StubBiometricAuthPort()
        biometricPort.setNextOutcome(.cancelled)
        let lockController = FaceIDLockController(
            authPort: biometricPort,
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(renderer: renderer, lockController: lockController)
        lockController.enableLock()

        let keyframe = try makeSampleKeyframe()
        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 1)
        #expect(sink.enqueuedCount == 1)

        let flushesBeforeInactive = sink.flushCount
        await store.handleScenePhaseChange(.inactive)
        #expect(lockController.isPrivacyBlanked)
        #expect(lockController.isLocked)
        #expect(lockController.shouldBlockVideoFrames)
        #expect(sink.flushCount > flushesBeforeInactive)
        #expect(store.isWorkspaceFocused == false)

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(lockController.isLocked)
        #expect(lockController.isPrivacyBlanked)

        #expect(await store.unlockWithFaceID() == false)
        #expect(biometricPort.promptCount == 1)
        #expect(lockController.lastAuthOutcome == .cancelled)
        #expect(lockController.shouldBlockVideoFrames)

        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 1)
        #expect(sink.enqueuedCount == 1)
        #expect(lockController.blockedFrameCount == 1)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            #expect(store.faceIDLockController.shouldBlockVideoFrames)
        }

        biometricPort.setNextOutcome(.authenticated)
        #expect(await store.unlockWithFaceID() == true)
        #expect(lockController.shouldBlockVideoFrames == false)

        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 2)
        #expect(sink.enqueuedCount == 2)
    }

    private func makeConnectedStore(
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

    private func makeSampleKeyframe() throws -> VideoFramePacket {
        try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
    }

    @Test("Face ID preference persists across restarts and disabled lock does not block return to active")
    func faceIDPreferencePersistsAndDisabledLockAllowsResume() async throws {
        let preferences = InMemoryClientPreferenceBackend()
        let firstController = FaceIDLockController(
            authPort: StubBiometricAuthPort(),
            preferences: preferences
        )
        #expect(firstController.isLockEnabled == false)
        firstController.enableLock()

        let reloadedController = FaceIDLockController(authPort: StubBiometricAuthPort(), preferences: preferences)
        #expect(reloadedController.isLockEnabled && reloadedController.isLocked && reloadedController.isPrivacyBlanked)
        #expect(await reloadedController.unlockSession() == true)
        #expect(await reloadedController.disableLock() == true)
        let keychain = InMemoryClientKeychainBackend()
        let sink = TrackingDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: renderer,
            faceIDLockController: reloadedController,
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        await store.handleScenePhaseChange(.inactive)
        #expect(reloadedController.isPrivacyBlanked == false)
        #expect(reloadedController.isLocked == false)

        await store.handleScenePhaseChange(.active)
        let keyframe = try makeSampleKeyframe()
        store.renderVideoPacket(keyframe)
        #expect(renderer.renderedFrameCount == 1)
    }

    @Test("Deactivation installs opaque window cover synchronously and clears displayed video frame")
    func synchronousDeactivationInstallsWindowCoverAndRemovesDisplayedFrame() async throws {
        try await assertSceneNotificationInstallsCoverAndOccludesWindow(
            notificationName: UIScene.willDeactivateNotification
        )
    }

    @Test("Scene background notification alone installs and raises opaque window cover synchronously")
    func sceneDidEnterBackgroundAloneInstallsWindowCoverAndOccludesWindow() async throws {
        try await assertSceneNotificationInstallsCoverAndOccludesWindow(
            notificationName: UIScene.didEnterBackgroundNotification,
            verifyReassertsCoverAboveNewSubview: true
        )
    }

    @Test("Backgrounding invalidates in-flight Face ID unlock while transient prompt inactivity completes on active")
    func backgroundingInvalidatesInFlightUnlockWhilePromptInactivitySucceedsOnActive() async throws {
        let sink = TrackingDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let gatedPort = GatedBiometricAuthPort()
        let lockController = FaceIDLockController(
            authPort: gatedPort,
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(renderer: renderer, lockController: lockController)
        lockController.enableLock()

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(lockController.isLocked)

        let staleUnlockTask = Task { @MainActor in
            await store.unlockWithFaceID()
        }
        await gatedPort.waitUntilPromptStarted()
        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.background)
        await gatedPort.resolvePrompt(with: .authenticated)
        #expect(await staleUnlockTask.value == false)

        await store.handleScenePhaseChange(.active)
        try #require(lockController.isLocked)
        #expect(lockController.shouldBlockVideoFrames)

        let liveUnlockTask = Task { @MainActor in
            await store.unlockWithFaceID()
        }
        await gatedPort.waitUntilPromptStarted()
        await store.handleScenePhaseChange(.inactive)
        await gatedPort.resolvePrompt(with: .authenticated)
        _ = await liveUnlockTask.value
        #expect(lockController.shouldBlockVideoFrames)

        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.active)
        #expect(lockController.isLocked == false)
        #expect(lockController.shouldBlockVideoFrames == false)
    }

    @Test("Face ID preference rejects enabling without biometrics and rejects changes while locked")
    func faceIDPreferenceRequiresBiometricsAndRejectsLockedChanges() async {
        let port = StubBiometricAuthPort()
        port.setAvailable(false)
        let preferences = InMemoryClientPreferenceBackend()
        let controller = FaceIDLockController(authPort: port, preferences: preferences)

        #expect(controller.enableLock() == false)
        #expect(controller.isLockEnabled == false)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey) == false)

        port.setAvailable(true)
        #expect(controller.enableLock() == true)
        #expect(controller.isLockEnabled == true)

        controller.handleSceneWillDeactivateOrBackground(isBackground: true)
        controller.handleSceneDidBecomeActive()
        #expect(controller.isLocked)

        #expect(await controller.disableLock() == false)
        #expect(port.promptCount == 0 && controller.isLockEnabled && controller.isLocked && controller.isPrivacyBlanked)
        #expect(preferences.bool(forKey: FaceIDLockController.preferenceKey) == true)

        #expect(await controller.unlockSession() == true)
        #expect(await controller.disableLock() == true)
        #expect(port.promptCount == 2 && controller.isLockEnabled == false)
    }

    @Test("Engaging app lock dismisses presented sheets so the unlock overlay is never covered")
    func engagingAppLockDismissesPresentedSheets() async throws {
        let sink = TrackingDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let biometricPort = StubBiometricAuthPort()
        let lockController = FaceIDLockController(
            authPort: biometricPort,
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(renderer: renderer, lockController: lockController)
        lockController.enableLock()
        store.upgradePromptReason = .manual

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntil { host.presentedViewController != nil }

            await store.handleScenePhaseChange(.background)
            await store.handleScenePhaseChange(.active)
            #expect(lockController.shouldBlockVideoFrames)

            let dismissed = await pollUntil(timeout: .seconds(2)) {
                host.presentedViewController == nil && store.upgradePromptReason == nil
            }
            #expect(dismissed)

            store.tailnetSignInSheet = .signIn
            store.upgradePromptReason = .cloudflareTunnel
            let latePresented = await pollUntil(timeout: .milliseconds(300)) {
                host.presentedViewController != nil
            }
            #expect(latePresented == false)
        }
    }
}

private struct PixelRGBA: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
}

private extension FaceIDLockTests {
    func assertSceneNotificationInstallsCoverAndOccludesWindow(
        notificationName: Notification.Name,
        verifyReassertsCoverAboveNewSubview: Bool = false
    ) async throws {
        let sink = AVSampleBufferDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let lockController = FaceIDLockController(
            authPort: StubBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = makeConnectedStore(renderer: renderer, lockController: lockController)
        lockController.enableLock()

        let keyframe = try makeSampleKeyframe()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntil { sink.displayLayer.superlayer != nil }
            store.renderVideoPacket(keyframe)
            try await waitUntil { sink.displayLayer.sampleBufferRenderer.displayedPixelBuffer() != nil }

            let sentinel = UIView(frame: host.view.bounds)
            sentinel.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
            sentinel.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.view.addSubview(sentinel)
            window.layoutIfNeeded()

            let beforeRGBA = try #require(Self.renderedCenterRGBA(of: window))
            #expect(beforeRGBA.red > 220)
            #expect(beforeRGBA.green < 30)
            #expect(beforeRGBA.blue < 30)

            let scene = try #require(window.windowScene)
            NotificationCenter.default.post(name: notificationName, object: scene)

            let expectedBackground = Self.resolvedRGBA(
                for: UIColor.systemBackground.resolvedColor(with: window.traitCollection)
            )
            let topView = window.subviews.last
            #expect(lockController.isPrivacyBlanked)
            #expect(lockController.isLocked)
            #expect(topView?.accessibilityIdentifier == "vetro.windowPrivacyCover")
            #expect(topView?.isOpaque == true)
            #expect(topView?.frame == window.bounds)
            let afterRGBA = try #require(Self.renderedCenterRGBA(of: window))
            #expect(abs(Int(afterRGBA.red) - Int(expectedBackground.red)) <= 4)
            #expect(abs(Int(afterRGBA.green) - Int(expectedBackground.green)) <= 4)
            #expect(abs(Int(afterRGBA.blue) - Int(expectedBackground.blue)) <= 4)

            if verifyReassertsCoverAboveNewSubview {
                let lateOverlay = UIView(frame: window.bounds)
                lateOverlay.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
                window.addSubview(lateOverlay)
                window.layoutIfNeeded()
                let exposedRGBA = try #require(Self.renderedCenterRGBA(of: window))
                #expect(exposedRGBA.red > 220)

                NotificationCenter.default.post(name: notificationName, object: scene)
                #expect(window.subviews.last?.accessibilityIdentifier == "vetro.windowPrivacyCover")
                let reoccludedRGBA = try #require(Self.renderedCenterRGBA(of: window))
                #expect(abs(Int(reoccludedRGBA.red) - Int(expectedBackground.red)) <= 4)
                #expect(abs(Int(reoccludedRGBA.green) - Int(expectedBackground.green)) <= 4)
                #expect(abs(Int(reoccludedRGBA.blue) - Int(expectedBackground.blue)) <= 4)
            }

            let flushedDisplayedImage = await pollUntil {
                sink.displayLayer.sampleBufferRenderer.displayedPixelBuffer() == nil
            }
            #expect(flushedDisplayedImage)
        }
    }

    static func renderedCenterRGBA(of window: UIWindow) -> PixelRGBA? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixel,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }
        context.translateBy(x: -window.bounds.midX, y: -window.bounds.midY)
        window.layer.render(in: context)
        return PixelRGBA(red: pixel[0], green: pixel[1], blue: pixel[2])
    }

    static func resolvedRGBA(for color: UIColor) -> PixelRGBA {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return PixelRGBA(
            red: UInt8(clamping: Int((red * 255).rounded())),
            green: UInt8(clamping: Int((green * 255).rounded())),
            blue: UInt8(clamping: Int((blue * 255).rounded()))
        )
    }

    func waitUntil(timeout: Duration = .seconds(2), condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for display layer state")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func pollUntil(timeout: Duration = .milliseconds(500), condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}
