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
        "Privacy flush replaces and releases the display layer [control:client-privacy-flush-ios27]",
        .enabled(if: FullRun.isOn)
    )
    func privacyFlushReplacesAndReleasesDisplayLayerThenResumesOnUnlock() async throws {
        let sink = AVSampleBufferDisplaySink()
        let store = makePrivacyFlushStore(sink: sink)
        let renderer = store.videoRenderer
        let lockController = store.faceIDLockController
        let (firstKeyframe, resumeKeyframe) = try makePrivacyFlushKeyframes()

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
            weak let previousRenderer = sink.displayLayer.sampleBufferRenderer
            let previousRevision = renderer.displayLayerRevision
            let scene = try #require(window.windowScene)

            window.rootViewController = nil
            NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)

            let coveredRevision = renderer.displayLayerRevision
            #expect(coveredRevision > previousRevision)
            let replacementLayer = sink.displayLayer
            #expect(replacementLayer !== previousLayer)
            #expect(replacementLayer.superlayer != nil)
            #expect(replacementLayer.sampleBufferRenderer.displayedPixelBuffer() == nil)
            try await waitUntilPrivacyCondition { previousLayer == nil && previousRenderer == nil }

            window.rootViewController = host
            window.layoutIfNeeded()

            await store.handleScenePhaseChange(.active)
            try await waitUntilPrivacyCondition { !lockController.shouldBlockVideoFrames }
            #expect(renderer.displayLayerRevision == coveredRevision)
            #expect(sink.displayLayer === replacementLayer)
            #expect(isLayer(replacementLayer, attachedTo: window.layer))

            store.renderVideoPacket(resumeKeyframe)
            try await waitUntilPrivacyCondition {
                replacementLayer.sampleBufferRenderer.displayedPixelBuffer() != nil
            }
            #expect(sink.displayLayer === replacementLayer)
            #expect(isLayer(replacementLayer, attachedTo: window.layer))
        }
    }

    private func makePrivacyFlushStore(sink: AVSampleBufferDisplaySink) -> WorkspaceStore {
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
        lockController.enableLock()
        return store
    }

    private func makePrivacyFlushKeyframes() throws -> (VideoFramePacket, VideoFramePacket) {
        let first = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264).keyframe
        let resumed = try VideoFramePacket(
            sequence: 1,
            timestampUs: first.timestampUs + 16667,
            codec: .h264,
            isKeyframe: true,
            width: first.width,
            height: first.height,
            payload: first.payload
        )
        return (first, resumed)
    }

    private func isLayer(_ layer: CALayer, attachedTo ancestor: CALayer) -> Bool {
        var current: CALayer? = layer
        while let candidate = current {
            if candidate === ancestor {
                return true
            }
            current = candidate.superlayer
        }
        return false
    }

    private func waitUntilPrivacyCondition(condition: @MainActor () -> Bool) async throws {
        while !autoreleasepool(invoking: condition) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}
