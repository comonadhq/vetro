import Foundation
import SwiftUI

extension EnvironmentValues {
    @Entry var trackpadPreviewTouch: UnitPoint?
}

struct TrackpadSurfaceView: UIViewRepresentable {
    let store: WorkspaceStore
    var isInputEnabled = true
    var isPrivacyLocked = false

    func makeUIView(context _: Context) -> TrackpadControlUIView {
        let view = TrackpadControlUIView(store: store)
        view.syncAccessibility(isInputEnabled: isInputEnabled, isPrivacyLocked: isPrivacyLocked)
        return view
    }

    func updateUIView(_ uiView: TrackpadControlUIView, context: Context) {
        uiView.store = store
        uiView.previewTouch = context.environment.trackpadPreviewTouch
        uiView.syncAccessibility(isInputEnabled: isInputEnabled, isPrivacyLocked: isPrivacyLocked)
    }
}

enum WorkspaceAccessibilityCopy {
    static let viewOnlyInputUnavailableHint: LocalizedStringResource = "Input is unavailable in View-Only mode."
    static let trackpadLabel: LocalizedStringResource = "Trackpad"

    static func videoSurfaceLabel(hostName: String) -> LocalizedStringResource {
        "\(hostName) screen"
    }

    static func videoSurfaceValue(
        hasRenderedFrame: Bool,
        isRelativeTrackpadModeActive: Bool
    ) -> LocalizedStringResource {
        guard hasRenderedFrame else {
            return "Waiting for the Mac screen"
        }
        return isRelativeTrackpadModeActive ? "Trackpad Mode" : "Direct Touch"
    }

    static func videoSurfaceHint(
        isInputEnabled: Bool,
        isRelativeTrackpadModeActive: Bool
    ) -> LocalizedStringResource {
        guard isInputEnabled else {
            return viewOnlyInputUnavailableHint
        }
        return isRelativeTrackpadModeActive
            ? "Relative trackpad gestures control your Mac across the full screen. Pinch to zoom."
            : "Direct touch controls your Mac screen. Pinch to zoom."
    }

    static func trackpadHint(isInputEnabled: Bool) -> LocalizedStringResource {
        isInputEnabled
            ? "Move your finger to move the Mac pointer. Tap to click."
            : viewOnlyInputUnavailableHint
    }

    static func dictationHint(isInputEnabled: Bool, isActive: Bool) -> LocalizedStringResource {
        if !isInputEnabled, !isActive {
            return viewOnlyInputUnavailableHint
        }
        return isActive ? "Stops dictating to your Mac" : "Dictates text directly to your Mac"
    }

    static func fullScreenTrackpadHint(isInputEnabled: Bool) -> LocalizedStringResource {
        isInputEnabled
            ? "Uses relative trackpad gestures across the full screen instead of direct touch"
            : viewOnlyInputUnavailableHint
    }

    static func remoteInputHint(isInputEnabled: Bool) -> LocalizedStringResource? {
        isInputEnabled ? nil : viewOnlyInputUnavailableHint
    }
}

extension IndirectPointerCaptureUIView {
    func syncAccessibility(
        hostName: String? = nil,
        isInputEnabled: Bool? = nil,
        hasRenderedFrame: Bool? = nil,
        isPrivacyLocked: Bool? = nil
    ) {
        if let hostName {
            accessibilityHostName = hostName
        }
        let privacyLocked = isPrivacyLocked ?? store.faceIDLockController.shouldBlockVideoFrames
        isAccessibilityElement = !privacyLocked
        accessibilityElementsHidden = privacyLocked
        guard !privacyLocked else {
            accessibilityIdentifier = nil
            accessibilityTraits = []
            accessibilityLabel = nil
            accessibilityValue = nil
            accessibilityHint = nil
            return
        }
        let resolvedName = resolvedAccessibilityHostName()
        let effectiveInput = isInputEnabled ?? store.isEffectiveInputEnabled
        let rendered = hasRenderedFrame ?? store.videoRenderer.hasRenderedFrame
        accessibilityIdentifier = "workspace.videoSurface"
        accessibilityTraits = [.allowsDirectInteraction]
        accessibilityLabel = String(localized: WorkspaceAccessibilityCopy.videoSurfaceLabel(hostName: resolvedName))
        accessibilityValue = String(localized: WorkspaceAccessibilityCopy.videoSurfaceValue(
            hasRenderedFrame: rendered,
            isRelativeTrackpadModeActive: isRelativeTrackpadModeActive
        ))
        accessibilityHint = String(localized: WorkspaceAccessibilityCopy.videoSurfaceHint(
            isInputEnabled: effectiveInput,
            isRelativeTrackpadModeActive: isRelativeTrackpadModeActive
        ))
    }

    private func resolvedAccessibilityHostName() -> String {
        if !accessibilityHostName.isEmpty {
            return accessibilityHostName
        }
        if case let .connected(connectedName, _, _) = store.connectionState, !connectedName.isEmpty {
            return connectedName
        }
        return String(localized: "Mac")
    }
}

extension TrackpadControlUIView {
    func syncAccessibility(isInputEnabled: Bool? = nil, isPrivacyLocked: Bool? = nil) {
        let privacyLocked = isPrivacyLocked ?? store.faceIDLockController.shouldBlockVideoFrames
        isAccessibilityElement = !privacyLocked
        accessibilityElementsHidden = privacyLocked
        guard !privacyLocked else {
            accessibilityIdentifier = nil
            accessibilityTraits = []
            accessibilityLabel = nil
            accessibilityHint = nil
            return
        }
        let effectiveInput = isInputEnabled ?? store.isEffectiveInputEnabled
        accessibilityIdentifier = "workspace.trackpadSurface"
        accessibilityTraits = [.allowsDirectInteraction]
        accessibilityLabel = String(localized: WorkspaceAccessibilityCopy.trackpadLabel)
        accessibilityHint = String(localized: WorkspaceAccessibilityCopy.trackpadHint(isInputEnabled: effectiveInput))
    }
}
