import CoreProtocol
import Foundation

enum SwipeDirection: String, CaseIterable, Equatable, Hashable, Sendable {
    case up
    case down
    case left
    case right
}

enum TouchGestureSurface: String, CaseIterable, Equatable, Hashable, Sendable {
    case trackpad
    case macPicture
    case both
}

enum TouchGestureCategory: String, CaseIterable, Identifiable, Sendable {
    case pointerAndScroll
    case keyboard
    case multiFingerSwipes
    case zoom

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .pointerAndScroll:
            "Pointer & Scroll"
        case .keyboard:
            "Keyboard"
        case .multiFingerSwipes:
            "Three- & Four-Finger Swipes"
        case .zoom:
            "Pinch & Zoom"
        }
    }
}

enum TouchGestureCapability: Equatable, Hashable, Sendable {
    case directTapClick(button: MouseButton, fingerCount: Int)
    case directAndTrackpadDrag
    case dragLock
    case spaceMouseButton
    case thumbRest
    case keyboardPull(KeyboardPull.Goal)
    case twoFingerScrollWithMomentum
    case swipe(fingers: [SwipeFingers], direction: SwipeDirection, action: SystemAction)
    case pinchMacContent
    case pinchLocalZoom
}

struct TouchGestureEntry: Identifiable, Equatable, Sendable {
    let id: String
    let category: TouchGestureCategory
    let surface: TouchGestureSurface
    let capability: TouchGestureCapability
    let title: LocalizedStringResource
    let gesture: LocalizedStringResource
    let detail: LocalizedStringResource
    let spokenLabel: LocalizedStringResource
    let systemImage: String
    let tint: KitTint

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.category == rhs.category
            && lhs.surface == rhs.surface
            && lhs.capability == rhs.capability
            && lhs.systemImage == rhs.systemImage
            && lhs.tint == rhs.tint
    }
}

enum TouchGestureCatalog {
    static let allEntries: [TouchGestureEntry] = [
        TouchGestureEntry(
            id: "tap-click",
            category: .pointerAndScroll,
            surface: .both,
            capability: .directTapClick(button: .left, fingerCount: 1),
            title: "Click",
            gesture: "Tap with one finger",
            detail: "Tap to click at the pointer. In Touch, tap the Mac picture to click there.",
            spokenLabel: "Click. Tap to click at the pointer. In Touch, tap the Mac picture to click there.",
            systemImage: "hand.tap",
            tint: .blue
        ),
        TouchGestureEntry(
            id: "two-finger-tap-right-click",
            category: .pointerAndScroll,
            surface: .both,
            capability: .directTapClick(button: .right, fingerCount: 2),
            title: "Secondary Click",
            gesture: "Tap with two fingers",
            detail: "Tap with two fingers on the Trackpad or Mac picture to right-click.",
            spokenLabel: "Secondary Click. Tap with two fingers on the Trackpad or Mac picture to right-click.",
            systemImage: "hand.point.up.left",
            tint: .indigo
        ),
        TouchGestureEntry(
            id: "drag",
            category: .pointerAndScroll,
            surface: .both,
            capability: .directAndTrackpadDrag,
            title: "Drag",
            gesture: "Hold, then drag",
            detail: "Hold briefly, then drag with a second finger. In Touch, hold until a ring shows, then slide.",
            spokenLabel: """
            Drag. Hold briefly, then drag with a second finger. In Touch, hold until you hear Held, then slide.
            """,
            systemImage: "arrow.up.and.down.and.arrow.left.and.right",
            tint: .teal
        ),
        TouchGestureEntry(
            id: "drag-lock",
            category: .pointerAndScroll,
            surface: .trackpad,
            capability: .dragLock,
            title: "Drag Lock",
            gesture: "Press and hold until it locks",
            detail: "Lift your finger and slide again as often as you want. Tap to drop the item.",
            spokenLabel: """
            Drag Lock. Press and hold until it locks. Lift your finger and slide again, then tap to drop.
            """,
            systemImage: "lock",
            tint: .teal
        ),
        TouchGestureEntry(
            id: "space-mouse-button",
            category: .pointerAndScroll,
            surface: .trackpad,
            capability: .spaceMouseButton,
            title: "Click with Space",
            gesture: "Move with one thumb, press Space with the other",
            detail: "While a finger moves the pointer, Space clicks. Hold Space to drag.",
            spokenLabel: "Click with Space. While a finger moves the pointer, Space clicks. Hold Space to drag.",
            systemImage: "space",
            tint: .orange
        ),
        TouchGestureEntry(
            id: "two-finger-scroll",
            category: .pointerAndScroll,
            surface: .both,
            capability: .twoFingerScrollWithMomentum,
            title: "Scroll with Momentum",
            gesture: "Drag with two fingers",
            detail: "Slide two fingers to scroll. In Touch, one finger on the Mac picture also scrolls.",
            spokenLabel: """
            Scroll with Momentum. Slide two fingers to scroll. In Touch, one finger on the Mac picture also scrolls.
            """,
            systemImage: "arrow.up.arrow.down",
            tint: .blue
        ),
        TouchGestureEntry(
            id: "two-thumb-rest",
            category: .keyboard,
            surface: .both,
            capability: .thumbRest,
            title: "Show or Hide Keyboard",
            gesture: "Rest both thumbs at the two sides",
            detail: "On a wide screen, keep both thumbs still until the rings close. Move them to take it back.",
            spokenLabel: """
            Show or Hide Keyboard. \
            Use the action Show Keyboard or Hide Keyboard on the Mac picture or the trackpad.
            """,
            systemImage: "hand.thumbsup",
            tint: .indigo
        ),
        TouchGestureEntry(
            id: "pull-v-up",
            category: .keyboard,
            surface: .both,
            capability: .keyboardPull(.show),
            title: "Show Keyboard",
            gesture: "Pull the V button up",
            detail: "The keyboard follows your thumb. Pull back to cancel.",
            spokenLabel: "Show Keyboard. Open Vetro Controls, then Keyboard.",
            systemImage: "keyboard",
            tint: .indigo
        ),
        TouchGestureEntry(
            id: "pull-handle-down",
            category: .keyboard,
            surface: .both,
            capability: .keyboardPull(.hide),
            title: "Hide Keyboard",
            gesture: "Pull the white arrow down",
            detail: "The arrow sits above the keys. A tap on it also hides the keyboard.",
            spokenLabel: "Hide Keyboard. Select the Hide Keyboard button above the keys.",
            systemImage: "keyboard.chevron.compact.down",
            tint: .indigo
        ),
        TouchGestureEntry(
            id: "swipe-three-up-mission-control",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.three], direction: .up, action: .missionControl),
            title: "Mission Control",
            gesture: "Three-finger swipe up",
            detail: "Swipe up with three fingers on the Trackpad or Mac picture to open Mission Control.",
            spokenLabel: "Mission Control. Three-finger swipe up on the Trackpad or Mac picture.",
            systemImage: "rectangle.3.group",
            tint: .purple
        ),
        TouchGestureEntry(
            id: "swipe-three-down-app-expose",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.three], direction: .down, action: .appExpose),
            title: "App Exposé",
            gesture: "Three-finger swipe down",
            detail: LocalizedStringResource(
                "Swipe down with three fingers on the Trackpad or Mac picture to show windows of the frontmost app."
            ),
            spokenLabel: "App Exposé. Three-finger swipe down on the Trackpad or Mac picture.",
            systemImage: "rectangle.on.rectangle",
            tint: .purple
        ),
        TouchGestureEntry(
            id: "swipe-three-left-next-space",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.three, .four], direction: .left, action: .spaceRight),
            title: "Next Space",
            gesture: "Three- or four-finger swipe left",
            detail: "Swipe left with three or four fingers on the Trackpad or Mac picture to move to the next Space.",
            spokenLabel: "Next Space. Three- or four-finger swipe left on the Trackpad or Mac picture.",
            systemImage: "arrow.right.square",
            tint: .purple
        ),
        TouchGestureEntry(
            id: "swipe-three-right-previous-space",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.three, .four], direction: .right, action: .spaceLeft),
            title: "Previous Space",
            gesture: "Three- or four-finger swipe right",
            detail: LocalizedStringResource(
                "Swipe right with three or four fingers on the Trackpad or Mac picture to move to the previous Space."
            ),
            spokenLabel: "Previous Space. Three- or four-finger swipe right on the Trackpad or Mac picture.",
            systemImage: "arrow.left.square",
            tint: .purple
        ),
        TouchGestureEntry(
            id: "swipe-four-up-apps",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.four], direction: .up, action: .showApps),
            title: "Apps",
            gesture: "Four-finger swipe up",
            detail: "Swipe up with four fingers on the Trackpad or Mac picture to open Apps on your Mac.",
            spokenLabel: "Apps. Four-finger swipe up on the Trackpad or Mac picture.",
            systemImage: "square.grid.3x3",
            tint: .orange
        ),
        TouchGestureEntry(
            id: "swipe-four-down-show-desktop",
            category: .multiFingerSwipes,
            surface: .both,
            capability: .swipe(fingers: [.four], direction: .down, action: .showDesktop),
            title: "Show Desktop",
            gesture: "Four-finger swipe down",
            detail: "Swipe down with four fingers on the Trackpad or Mac picture to reveal the Desktop.",
            spokenLabel: "Show Desktop. Four-finger swipe down on the Trackpad or Mac picture.",
            systemImage: "macwindow.on.rectangle",
            tint: .orange
        ),
        TouchGestureEntry(
            id: "pinch-mac-content",
            category: .zoom,
            surface: .trackpad,
            capability: .pinchMacContent,
            title: "Zoom Mac Content",
            gesture: "Pinch on the Trackpad",
            detail: "Pinch with two fingers on the Trackpad to zoom inside Mac apps.",
            spokenLabel: "Zoom Mac Content. Pinch with two fingers on the Trackpad to zoom inside Mac apps.",
            systemImage: "plus.magnifyingglass",
            tint: .green
        ),
        TouchGestureEntry(
            id: "pinch-local-view",
            category: .zoom,
            surface: .macPicture,
            capability: .pinchLocalZoom,
            title: "Zoom Screen Locally",
            gesture: "Pinch on the Mac picture",
            detail: "Pinch on the Mac picture to make it bigger on this device.",
            spokenLabel: "Zoom Screen Locally. Pinch on the Mac picture to zoom in on the view.",
            systemImage: "arrow.up.left.and.arrow.down.right",
            tint: .green
        )
    ]

    static func entries(in category: TouchGestureCategory) -> [TouchGestureEntry] {
        allEntries.filter { $0.category == category }
    }

    static func swipeAction(for fingers: SwipeFingers, direction: SwipeDirection) -> SystemAction? {
        for entry in allEntries {
            if case let .swipe(entryFingers, entryDirection, action) = entry.capability,
               entryFingers.contains(fingers),
               entryDirection == direction {
                return action
            }
        }
        return nil
    }
}
