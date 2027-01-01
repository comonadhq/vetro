import Foundation

enum FunctionPlace: Equatable, Sendable {
    case controls
    case zoomPill
    case commands
    case windows
    case thisMac
    case macKeyboard
    case shortcutBar
    case macPicture
    case firstScreen
    case macDetails
    case settings(SettingsDestination)
    case paymentPage

    var settingsDestination: SettingsDestination? {
        if case let .settings(destination) = self { destination } else { nil }
    }

    var needsSession: Bool {
        switch self {
        case .controls, .zoomPill, .commands, .windows, .thisMac, .macKeyboard, .shortcutBar, .macPicture: true
        case .firstScreen, .macDetails, .settings, .paymentPage: false
        }
    }
}

struct VetroFunction: Identifiable, Sendable {
    let id: String
    let place: FunctionPlace
    let title: LocalizedStringResource
    let sentence: LocalizedStringResource
    let glyph: KitRowGlyph
    var words: [LocalizedStringResource] = []
    var need: FunctionNeed = .nothing
}

extension VetroFunction: Equatable {
    static func == (first: Self, second: Self) -> Bool {
        first.id == second.id
    }
}

extension VetroFunction {
    static let all = controls + windows + thisMac + ofOneMac + settings
}
