import Foundation

enum MacDetailsPage: Equatable, Sendable {
    case cloudflareSignIn(hostname: String)
    case awayAccess
    case awaySignIn
    #if VETRO_WORD_LINE
        case microphone
    #endif

    var id: String {
        switch self {
        case let .cloudflareSignIn(hostname): hostname
        case .awayAccess, .awaySignIn: "awayAccess"
        #if VETRO_WORD_LINE
            case .microphone: "microphone"
        #endif
        }
    }

    var opensAgainAfterLock: Bool {
        switch self {
        case .cloudflareSignIn, .awayAccess, .awaySignIn: true
        #if VETRO_WORD_LINE
            case .microphone: false
        #endif
        }
    }
}

enum WorkspacePage: Equatable, Identifiable, Sendable {
    case settings
    case gestures
    case macDetails(PairedHostRecord)
    case macDetailsPage(PairedHostRecord, MacDetailsPage)
    case ownMac

    var id: String {
        switch self {
        case .settings: "settings"
        case .gestures: "gestures"
        case let .macDetails(host): host.publicKeyHex
        case let .macDetailsPage(host, page): host.publicKeyHex + page.id
        case .ownMac: "ownMac"
        }
    }

    var opensAgainAfterLock: Bool {
        switch self {
        case .settings, .gestures, .macDetails, .ownMac: true
        case let .macDetailsPage(_, page): page.opensAgainAfterLock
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

    mutating func show(_ page: MacDetailsPage?) {
        macDetails = page
        if page == nil {
            cloudflareClientIDs = [:]
        }
    }
}
