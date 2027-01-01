import CoreProtocol
import Foundation
import SwiftUI

extension EnvironmentValues {
    @Entry var trackpadPreviewTouch: UnitPoint?
}

struct TrackpadSurfaceView: UIViewRepresentable {
    let store: WorkspaceStore
    var isInputEnabled = true
    var isPrivacyLocked = false
    var takesInput = true
    var mode: VetroFunction?
    var coveredByControls = false

    func makeUIView(context _: Context) -> TrackpadControlUIView {
        let view = TrackpadControlUIView(store: store)
        view.syncAccessibility(
            isInputEnabled: isInputEnabled,
            isPrivacyLocked: isPrivacyLocked,
            covered: coveredByControls
        )
        return view
    }

    func updateUIView(_ uiView: TrackpadControlUIView, context: Context) {
        uiView.store = store
        uiView.dotRenderer.apply(context.environment.vetroOptics)
        uiView.dotRenderer.restOpacity = TrackpadRest.opacity(
            takesInput: takesInput,
            isDark: context.environment.colorScheme == .dark,
            hasMoreContrast: context.environment.colorSchemeContrast == .increased
        )
        uiView.previewTouch = context.environment.trackpadPreviewTouch
        uiView.syncAccessibility(
            isInputEnabled: isInputEnabled,
            isPrivacyLocked: isPrivacyLocked,
            covered: coveredByControls
        )
    }
}

enum WorkspaceAccessibilityCopy {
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
        return isRelativeTrackpadModeActive ? "Pointer" : "Touch"
    }

    static func refusalHint(_ block: InputBlockReason?) -> LocalizedStringResource {
        guard let block, block != .viewOnly else {
            return ControlRefusal.text
        }
        return LocalizedStringResource(stringLiteral: FunctionBlock.macRefuses(block).text)
    }

    static let waitingForAnswerHint: LocalizedStringResource =
        "Answer the request first. Pinch to zoom."

    static func videoSurfaceHint(
        isInputEnabled: Bool,
        block: InputBlockReason? = nil,
        isRelativeTrackpadModeActive: Bool,
        rules: PictureTouchRules
    ) -> LocalizedStringResource {
        guard isInputEnabled else {
            return refusalHint(block)
        }
        guard !isRelativeTrackpadModeActive else {
            return "Relative trackpad gestures control your Mac across the full screen. Pinch to zoom."
        }
        return rules == .classic
            ? "Direct touch controls your Mac screen. Pinch to zoom."
            : """
            Slide one finger to scroll. Hold, then slide to move things. Hold and lift for the menu. Pinch to zoom.
            """
    }

    static func trackpadHint(isInputEnabled: Bool, block: InputBlockReason? = nil) -> LocalizedStringResource {
        isInputEnabled
            ? "Move your finger to move the Mac pointer. Tap to click."
            : refusalHint(block)
    }

    static func dictationHint(
        isInputEnabled: Bool,
        block: InputBlockReason? = nil,
        isActive: Bool
    ) -> LocalizedStringResource {
        if !isInputEnabled, !isActive {
            return refusalHint(block)
        }
        return isActive ? "Stops dictating to your Mac" : "Dictates text directly to your Mac"
    }

    static func remoteInputHint(isInputEnabled: Bool, block: InputBlockReason? = nil) -> LocalizedStringResource? {
        isInputEnabled ? nil : refusalHint(block)
    }
}

extension IndirectPointerCaptureUIView {
    func syncAccessibility(
        hostName: String? = nil,
        isInputEnabled: Bool? = nil,
        hasRenderedFrame: Bool? = nil,
        isPrivacyLocked: Bool? = nil,
        covered: Bool = false
    ) {
        if let hostName {
            accessibilityHostName = hostName
        }
        let privacyLocked = isPrivacyLocked ?? store.faceIDLockController.shouldBlockVideoFrames
        let hidden = privacyLocked || covered
        accessibilityElementsHidden = hidden
        isAccessibilityElement = !hidden
        guard !hidden else {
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
        if let mode, rendered, effectiveInput {
            accessibilityValue = String(localized: mode.title)
            accessibilityHint = String(localized: mode.sentence)
            syncActions(from: store, offersDragLock: false)
            return
        }
        accessibilityValue = String(localized: WorkspaceAccessibilityCopy.videoSurfaceValue(
            hasRenderedFrame: rendered,
            isRelativeTrackpadModeActive: isRelativeTrackpadModeActive
        ))
        let touchHint = WorkspaceAccessibilityCopy.videoSurfaceHint(
            isInputEnabled: effectiveInput,
            block: store.inputBlockReason,
            isRelativeTrackpadModeActive: isRelativeTrackpadModeActive,
            rules: store.pictureTouchRules
        )
        let hint = store.isAnswerPanelOpen ? WorkspaceAccessibilityCopy.waitingForAnswerHint : touchHint
        accessibilityHint = String(localized: hint)
        syncActions(from: store, offersDragLock: isRelativeTrackpadModeActive)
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
    func syncAccessibility(isInputEnabled: Bool? = nil, isPrivacyLocked: Bool? = nil, covered: Bool = false) {
        let privacyLocked = isPrivacyLocked ?? store.faceIDLockController.shouldBlockVideoFrames
        let hidden = privacyLocked || covered
        accessibilityElementsHidden = hidden
        isAccessibilityElement = !hidden
        guard !hidden else {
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
        accessibilityHint = String(
            localized: store.drawsWithPencil
                ? VetroFunction.pencil.sentence
                : WorkspaceAccessibilityCopy.trackpadHint(isInputEnabled: effectiveInput, block: store.inputBlockReason)
        )
        accessibilityValue = store.dragLock.spokenValue.map { String(localized: $0) }
        syncActions(from: store, offersDragLock: true)
    }
}

extension DragLockCue {
    var spokenValue: LocalizedStringResource? {
        switch self {
        case .none: nil
        case .ready: "Slide to drag"
        case .locked: "Tap to drop"
        }
    }
}

private extension UIView {
    func syncActions(from store: WorkspaceStore, offersDragLock: Bool) {
        let dragLock = offersDragLock && store.isEffectiveInputEnabled ? [dragLockAction(of: store)] : []
        accessibilityCustomActions = dragLock + [keyboardAction(of: store)]
    }

    private func dragLockAction(of store: WorkspaceStore) -> UIAccessibilityCustomAction {
        let isLocked = store.dragLock != .none
        return UIAccessibilityCustomAction(
            name: String(localized: isLocked ? "Drop" : "Lock Drag")
        ) { [weak store] _ in
            guard let store else {
                return false
            }
            return isLocked ? store.dropLockedItem() : store.lockDrag()
        }
    }

    private func keyboardAction(of store: WorkspaceStore) -> UIAccessibilityCustomAction {
        let isShown = store.shownKeyboard != nil
        return UIAccessibilityCustomAction(
            name: String(localized: isShown ? "Hide Keyboard" : "Show Keyboard")
        ) { [weak store] _ in
            guard let store else {
                return false
            }
            store.showKeyboard(!isShown)
            return true
        }
    }
}
