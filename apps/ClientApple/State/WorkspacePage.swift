import Foundation

enum MacDetailsPage: Equatable, Sendable {
    case cloudflareSignIn(hostname: String)
    case awayAccess

    var id: String {
        switch self {
        case let .cloudflareSignIn(hostname): hostname
        case .awayAccess: "awayAccess"
        }
    }
}

enum WorkspacePage: Equatable, Identifiable, Sendable {
    case settings
    case gestures
    case macDetails(PairedHostRecord)
    case macDetailsPage(PairedHostRecord, MacDetailsPage)

    var id: String {
        switch self {
        case .settings: "settings"
        case .gestures: "gestures"
        case let .macDetails(host): host.publicKeyHex
        case let .macDetailsPage(host, page): host.publicKeyHex + page.id
        }
    }
}

struct PairingDraft: Equatable, Sendable {
    var input = ManualPairingInput()
    var showsValues = false
}

struct LeftPages: Equatable, Sendable {
    var settings: SettingsDestination?
    var macDetails: MacDetailsPage?
    var pairing: PairingDraft?
    var cloudflareClientIDs: [String: String] = [:]
}
