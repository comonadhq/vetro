import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Session VoiceOver Surfaces and View-Only Hints")
struct VoiceOverAccessibilityTests {
    @Test(
        "Video and trackpad allow direct interaction and view-only hints [control:client-voiceover-direct-interaction]"
    )
    func videoSurfaceAndTrackpadAllowDirectInteractionAndSpeakViewOnlyHints() {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)

        let videoSurface = IndirectPointerCaptureUIView(store: store, hostName: "Studio Mac")
        #expect(videoSurface.isAccessibilityElement)
        #expect(videoSurface.accessibilityIdentifier == "workspace.videoSurface")
        #expect(videoSurface.accessibilityLabel == "Studio Mac screen")
        #expect(videoSurface.accessibilityTraits.contains(.allowsDirectInteraction))
        #expect(videoSurface.accessibilityHint == "Direct touch controls your Mac screen. Pinch to zoom.")

        videoSurface.isRelativeTrackpadModeActive = true
        #expect(
            videoSurface.accessibilityHint
                == "Relative trackpad gestures control your Mac across the full screen. Pinch to zoom."
        )

        let trackpad = TrackpadControlUIView(store: store)
        #expect(trackpad.isAccessibilityElement)
        #expect(trackpad.accessibilityIdentifier == "workspace.trackpadSurface")
        #expect(trackpad.accessibilityLabel == "Trackpad")
        #expect(trackpad.accessibilityTraits.contains(.allowsDirectInteraction))
        #expect(trackpad.accessibilityHint == "Move your finger to move the Mac pointer. Tap to click.")

        let cursorIndicator = PredictedCursorIndicatorUIView()
        #expect(!cursorIndicator.isAccessibilityElement)
        #expect(cursorIndicator.accessibilityElementsHidden)

        let unavailable = String(localized: WorkspaceAccessibilityCopy.viewOnlyInputUnavailableHint)
        #expect(unavailable == "Input is unavailable in View-Only mode.")

        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: false)
        videoSurface.syncAccessibility()
        trackpad.syncAccessibility()
        #expect(videoSurface.accessibilityHint == unavailable)
        #expect(trackpad.accessibilityHint == unavailable)
        #expect(String(localized: WorkspaceAccessibilityCopy.dictationHint(isInputEnabled: false, isActive: false))
            == unavailable)
        #expect(String(localized: WorkspaceAccessibilityCopy.fullScreenTrackpadHint(isInputEnabled: false))
            == unavailable)
        #expect(WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: false)?.key
            == WorkspaceAccessibilityCopy.viewOnlyInputUnavailableHint.key)
        #expect(DisplayFocusSheetView.virtualDisplayUnavailableHint(canMutate: false)?.key
            == WorkspaceAccessibilityCopy.viewOnlyInputUnavailableHint.key)
        #expect(DisplayFocusSheetView.virtualDisplayUnavailableHint(canMutate: true) == nil)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        store.activeHostAccessLevel = .readOnlyDueToTierLimit
        videoSurface.syncAccessibility()
        trackpad.syncAccessibility()
        #expect(!store.isEffectiveInputEnabled)
        #expect(videoSurface.accessibilityHint == unavailable)
        #expect(trackpad.accessibilityHint == unavailable)
    }

    @Test("Resource uptime produces human-readable spoken text for VoiceOver")
    func resourceUptimeProducesHumanReadableSpokenText() {
        let spoken = ResourceSheetFormatter.formatSpokenUptime(seconds: 188_100)
        #expect(spoken.contains("2"))
        #expect(spoken.contains("4"))
        #expect(spoken.contains("15"))
        #expect(!spoken.contains("2d "))
    }
}
