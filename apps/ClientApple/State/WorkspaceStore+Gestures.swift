import Foundation

struct ClientTouchAndToolbarState {
    var practice: FirstPractice?
    var hasEndedPractice = false
    var shownHints: Set<HintTopic> = []
    var waitingHint: HintTopic?
    var namesTrackpad = false
    var toolbarConfiguration: KeyboardToolbarConfiguration = .default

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
