import Foundation

struct ClientTouchAndToolbarState {
    var activeGestureSheet: TouchGestureSheetMode?
    var hasDismissedGestureGuide = false
    var toolbarConfiguration: KeyboardToolbarConfiguration = .default
    var isToolbarEditorPresented = false
    var isFullScreenTrackpadMode = false

    static func initial(from config: ClientProductivityConfiguration) -> Self {
        Self(
            activeGestureSheet: nil,
            hasDismissedGestureGuide: config.gestureGuideDefaults?.bool(
                forKey: TouchGestureGuidePreference.dismissedStorageKey
            ) ?? false,
            toolbarConfiguration: KeyboardToolbarPreference.load(from: config.toolbarDefaults),
            isToolbarEditorPresented: false
        )
    }
}

enum TouchGestureSheetMode: String, Identifiable, Equatable, Sendable {
    case firstRunGuide
    case gestureList

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .firstRunGuide:
            "Touch Gestures"
        case .gestureList:
            "Gesture List"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .firstRunGuide:
            "Scroll, swipe with three or four fingers, and pinch to control your Mac."
        case .gestureList:
            "Touch gestures supported on this device."
        }
    }
}

enum TouchGestureGuidePreference {
    static let dismissedStorageKey = "uk.co.comonad.vetro.client.touchGestureGuideDismissed"
}

extension WorkspaceStore {
    var activeGestureSheet: TouchGestureSheetMode? {
        get { touchAndToolbar.activeGestureSheet }
        set { touchAndToolbar.activeGestureSheet = newValue }
    }

    var hasDismissedGestureGuide: Bool {
        touchAndToolbar.hasDismissedGestureGuide
    }

    var isFullScreenTrackpadMode: Bool {
        touchAndToolbar.isFullScreenTrackpadMode
    }

    func toggleFullScreenTrackpadMode() {
        setFullScreenTrackpadMode(!touchAndToolbar.isFullScreenTrackpadMode)
    }

    func setFullScreenTrackpadMode(_ enabled: Bool) {
        guard touchAndToolbar.isFullScreenTrackpadMode != enabled else {
            return
        }
        touchAndToolbar.isFullScreenTrackpadMode = enabled
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let cancelledPicture = pictureTouchEngine.cancelActiveTouches(
            cursor: &cursorState,
            emitScrollCancel: true
        )
        dispatchCancelledTouchOutput(cancelledPicture, scrollSource: .directPicture)
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(
            cursor: &cursorState,
            emitScrollCancel: true
        )
        dispatchCancelledTouchOutput(cancelledTrackpad, scrollSource: .trackpad)
    }

    func resetFullScreenTrackpadModeForSessionEnd() {
        touchAndToolbar.isFullScreenTrackpadMode = false
    }

    func presentGestureGuideIfNeededForConnectedSession() {
        guard !touchAndToolbar.hasDismissedGestureGuide,
              touchAndToolbar.activeGestureSheet == nil,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            return
        }
        touchAndToolbar.activeGestureSheet = .firstRunGuide
    }

    func openGestureList() {
        touchAndToolbar.activeGestureSheet = .gestureList
    }

    func dismissGestureSheet(markFirstRunDismissed: Bool = true) {
        if touchAndToolbar.activeGestureSheet == .firstRunGuide, markFirstRunDismissed {
            touchAndToolbar.hasDismissedGestureGuide = true
            productivityConfig.gestureGuideDefaults?.set(
                true,
                forKey: TouchGestureGuidePreference.dismissedStorageKey
            )
        }
        touchAndToolbar.activeGestureSheet = nil
    }
}
