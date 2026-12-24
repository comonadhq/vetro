import Foundation

struct ClientTouchAndToolbarState {
    var isGestureListPresented = false
    var practice: FirstPractice?
    var hasEndedPractice = false
    var shownHints: Set<ScreenTool> = []
    var waitingHint: ScreenTool?
    var toolbarConfiguration: KeyboardToolbarConfiguration = .default
    var isToolbarEditorPresented = false

    static func initial(from config: ClientProductivityConfiguration) -> Self {
        Self(
            hasEndedPractice: config.gestureGuideDefaults?.bool(
                forKey: TouchGestureGuidePreference.dismissedStorageKey
            ) ?? false,
            shownHints: ToolHintPreference.load(from: config.gestureGuideDefaults),
            toolbarConfiguration: KeyboardToolbarPreference.load(from: config.toolbarDefaults)
        )
    }
}

enum TouchGestureGuidePreference {
    static let dismissedStorageKey = "uk.co.comonad.vetro.client.touchGestureGuideDismissed"
}

extension WorkspaceStore {
    var isGestureListPresented: Bool {
        touchAndToolbar.isGestureListPresented
    }

    func openGestureList() {
        touchAndToolbar.isGestureListPresented = true
    }

    func closeGestureList() {
        touchAndToolbar.isGestureListPresented = false
    }
}
