import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

private struct AccessibilityLockBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

extension FaceIDLockColdLaunchAndDisableTests {
    @Test("The lid only opens for the visible lock after a successful active unlock")
    func privacyMarkOpening() async {
        let preferences = InMemoryClientPreferenceBackend()
        preferences.set(true, forKey: FaceIDLockController.preferenceKey)
        let lock = FaceIDLockController(authPort: AccessibilityLockBiometricPort(), preferences: preferences)
        let generation = lock.lockGeneration
        func opens(_ policy: VetroOpticalPolicy = .init()) -> Bool {
            PrivacyLockLayer.opens(lock, displayedLock: generation, optics: policy)
        }
        #expect(!opens())
        #expect(await lock.unlockSession())
        #expect(opens())
        #expect(!opens(.init(reduceMotion: true)))
        #expect(!opens(.init(active: false)))
        #expect(!opens(.init(lowPower: true)))
        #expect(!PrivacyLockLayer.opens(lock, displayedLock: nil, optics: .init()))
        lock.handleSceneWillDeactivateOrBackground(isBackground: true)
        #expect(!opens())
        lock.handleSceneDidBecomeActive()
        #expect(await lock.unlockSession())
        #expect(!opens())
    }

    @Test(
        "Cold launch lock unmounts workspace surfaces [control:client-applock-uikit-surfaces]"
    )
    func coldLaunchLockUnmountsWorkspaceSurfacesAndHidesUIKitAccessibility() async throws {
        let preferences = InMemoryClientPreferenceBackend()
        preferences.set(true, forKey: FaceIDLockController.preferenceKey)
        let controller = FaceIDLockController(
            authPort: AccessibilityLockBiometricPort(),
            preferences: preferences
        )
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: controller,
            enableBonjour: false
        )
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Alex Mac", displays: [display], hostInputEnabled: true)

        let directVideoView = IndirectPointerCaptureUIView(store: store, hostName: "Alex Mac")
        let directTrackpadView = TrackpadControlUIView(store: store)
        #expect(directVideoView.isAccessibilityElement == false)
        #expect(directVideoView.accessibilityElementsHidden == true)
        #expect(directVideoView.accessibilityIdentifier == nil)
        #expect(directVideoView.accessibilityLabel == nil)
        #expect(directTrackpadView.isAccessibilityElement == false)
        #expect(directTrackpadView.accessibilityElementsHidden == true)
        #expect(directTrackpadView.accessibilityIdentifier == nil)
        #expect(directTrackpadView.accessibilityLabel == nil)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let host = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            #expect(firstDescendant(of: IndirectPointerCaptureUIView.self, in: window) == nil)
            #expect(firstDescendant(of: TrackpadControlUIView.self, in: window) == nil)

            #expect(await store.unlockWithFaceID() == true)
            let (videoSurface, trackpadSurface) = try await waitForWorkspaceSurfaces(in: window)
            #expect(videoSurface.isAccessibilityElement == true)
            #expect(videoSurface.accessibilityElementsHidden == false)
            #expect(videoSurface.accessibilityIdentifier == "workspace.videoSurface")
            #expect(videoSurface.accessibilityLabel?.contains("Alex Mac") == true)
            #expect(trackpadSurface.isAccessibilityElement == true)
            #expect(trackpadSurface.accessibilityElementsHidden == false)
            #expect(trackpadSurface.accessibilityIdentifier == "workspace.trackpadSurface")

            await store.handleScenePhaseChange(.background)
            let unmounted = try await waitUntilWorkspaceSurfacesRemoved(in: window)
            #expect(unmounted == true)
        }
    }
}

private extension FaceIDLockColdLaunchAndDisableTests {
    func waitForWorkspaceSurfaces(
        in window: UIWindow,
        timeout: Duration = .seconds(2)
    ) async throws -> (IndirectPointerCaptureUIView, TrackpadControlUIView) {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            if let video = firstDescendant(of: IndirectPointerCaptureUIView.self, in: window),
               let trackpad = firstDescendant(of: TrackpadControlUIView.self, in: window) {
                return (video, trackpad)
            }
            if clock.now >= deadline {
                let video = try #require(firstDescendant(of: IndirectPointerCaptureUIView.self, in: window))
                let trackpad = try #require(firstDescendant(of: TrackpadControlUIView.self, in: window))
                return (video, trackpad)
            }
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func waitUntilWorkspaceSurfacesRemoved(
        in window: UIWindow,
        timeout: Duration = .seconds(2)
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            let removed = firstDescendant(of: IndirectPointerCaptureUIView.self, in: window) == nil
                && firstDescendant(of: TrackpadControlUIView.self, in: window) == nil
            if removed || clock.now >= deadline {
                return removed
            }
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func firstDescendant<ViewType: UIView>(of type: ViewType.Type, in root: UIView) -> ViewType? {
        if let matched = root as? ViewType {
            return matched
        }
        for subview in root.subviews {
            if let matched = firstDescendant(of: type, in: subview) {
                return matched
            }
        }
        return nil
    }
}
