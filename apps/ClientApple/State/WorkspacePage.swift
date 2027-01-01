import Foundation

enum MacDetailsPage: Equatable, Sendable {
    case connectionCheck
    case cloudflareSignIn(hostname: String)
    case awayAccess
    #if VETRO_WORD_LINE
        case microphone
    #endif

    var id: String {
        switch self {
        case .connectionCheck: "connectionCheck"
        case let .cloudflareSignIn(hostname): hostname
        case .awayAccess: "awayAccess"
        #if VETRO_WORD_LINE
            case .microphone: "microphone"
        #endif
        }
    }
}

enum WorkspacePage: Equatable, Identifiable, Sendable {
    case settings
    case macDetails(PairedHostRecord)
    case macDetailsPage(PairedHostRecord, MacDetailsPage)
    case ownMac

    var id: String {
        switch self {
        case .settings: "settings"
        case let .macDetails(host): host.publicKeyHex
        case let .macDetailsPage(host, page): host.publicKeyHex + page.id
        case .ownMac: "ownMac"
        }
    }
}
