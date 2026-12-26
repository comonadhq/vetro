import Foundation

enum MacDetailsPage: Equatable, Sendable {
    case connectionCheck
    case cloudflareSignIn(hostname: String)

    var id: String {
        switch self {
        case .connectionCheck: "connectionCheck"
        case let .cloudflareSignIn(hostname): hostname
        }
    }
}

enum WorkspacePage: Equatable, Identifiable, Sendable {
    case settings
    case macDetails(PairedHostRecord)
    case macDetailsPage(PairedHostRecord, MacDetailsPage)

    var id: String {
        switch self {
        case .settings: "settings"
        case let .macDetails(host): host.publicKeyHex
        case let .macDetailsPage(host, page): host.publicKeyHex + page.id
        }
    }
}
