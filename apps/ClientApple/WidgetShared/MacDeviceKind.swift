import Foundation

enum MacDeviceKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case laptop
    case desktop
    case mini
    case studio

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .laptop: "MacBook"
        case .desktop: "Desktop Mac"
        case .mini: "Mac mini"
        case .studio: "Mac Studio"
        }
    }

    var systemImage: String {
        switch self {
        case .laptop: "laptopcomputer"
        case .desktop: "desktopcomputer"
        case .mini: "macmini.fill"
        case .studio: "macstudio.fill"
        }
    }
}
