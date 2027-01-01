import Foundation

enum GamepadTool: String, CaseIterable, Identifiable, Sendable {
    case leave
    case touches
    case settings

    var id: Self {
        self
    }

    func title(touchesPicture: Bool) -> LocalizedStringResource {
        switch self {
        case .leave: "Leave Gamepad"
        case .touches: touchesPicture ? "Show the Gamepad" : "Touch the Mac Picture"
        case .settings: "Gamepad Settings"
        }
    }

    func systemImage(touchesPicture: Bool) -> String {
        switch self {
        case .leave: "xmark"
        case .touches: touchesPicture ? "gamecontroller.fill" : "hand.point.up.left.fill"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct GamepadTools {
    let touchesPicture: Bool
    let perform: (GamepadTool) -> Void
}
