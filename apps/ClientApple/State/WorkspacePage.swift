import Foundation

enum WorkspacePage: Equatable, Identifiable, Sendable {
    case settings
    case macDetails(PairedHostRecord)

    var id: String {
        switch self {
        case .settings: "settings"
        case let .macDetails(host): host.publicKeyHex
        }
    }
}
