import AVFoundation
import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

private struct AlwaysAuthenticatedBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

extension FaceIDLockTests {
    @Test(
        "Privacy flush replaces and releases the display layer [control:client-privacy-flush-ios27]"
    )
    func privacyFlushReplacesAndReleasesDisplayLayerThenResumesOnUnlock() async throws {
        let sink = AVSampleBufferDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        let lockController = FaceIDLockController(
            authPort: AlwaysAuthenticatedBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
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
        lockController.setLockEnabled(true)

        let firstKeyframe = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        let resumeKeyframe = try VideoFramePacket(
            sequence: 1,
            timestampUs: firstKeyframe.timestampUs + 16667,
            codec: .h264,
            isKeyframe: true,
            width: firstKeyframe.width,
            height: firstKeyframe.height,
            payload: firstKeyframe.payload
        )

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntilPrivacyCondition { sink.displayLayer.superlayer != nil }
            store.renderVideoPacket(firstKeyframe)
            try await waitUntilPrivacyCondition {
                sink.displayLayer.sampleBufferRenderer.displayedPixelBuffer() != nil
            }

            weak let previousLayer = sink.displayLayer
            let previousRevision = renderer.displayLayerRevision
            let scene = try #require(window.windowScene)

            window.rootViewController = nil
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)

            #expect(renderer.displayLayerRevision > previousRevision)
            #expect(sink.displayLayer !== previousLayer)
            #expect(sink.displayLayer.superlayer != nil)
            #expect(sink.displayLayer.sampleBufferRenderer.displayedPixelBuffer() == nil)
            try await waitUntilPrivacyCondition { previousLayer == nil }

            window.rootViewController = host
            window.layoutIfNeeded()

            await store.handleScenePhaseChange(.background)
            await store.handleScenePhaseChange(.active)
            #expect(await store.unlockWithFaceID() == true)
            #expect(lockController.shouldBlockVideoFrames == false)

            store.renderVideoPacket(resumeKeyframe)
            try await waitUntilPrivacyCondition {
                sink.displayLayer.sampleBufferRenderer.displayedPixelBuffer() != nil
            }
        }
    }

    private func waitUntilPrivacyCondition(condition: @MainActor () -> Bool) async throws {
        while !autoreleasepool(invoking: condition) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
