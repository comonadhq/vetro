import Foundation
import TransportCore

enum MacWay: CaseIterable, Sendable {
    case wifi
    case tailscale
    case cloudflare

    init(_ route: TransportRoute) {
        self = switch route {
        case .localNetwork: .wifi
        case .tailnet: .tailscale
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: .cloudflare
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .wifi: "Wi-Fi"
        case .tailscale: "Tailscale"
        case .cloudflare: "Cloudflare"
        }
    }

    var line: LocalizedStringResource {
        switch self {
        case .wifi: "At home, on the same Wi-Fi or cable network"
        case .tailscale: "From anywhere, with your own account"
        case .cloudflare: "From anywhere, on your own web address"
        }
    }

    var connectedLine: LocalizedStringResource {
        switch self {
        case .wifi: "Connected on this network"
        case .tailscale: "Connected with Tailscale"
        case .cloudflare: "Connected with Cloudflare"
        }
    }

    var systemImage: String {
        switch self {
        case .wifi: "wifi"
        case .tailscale: "point.3.connected.trianglepath.dotted"
        case .cloudflare: "cloud.fill"
        }
    }
}

enum WayState: CaseIterable, Sendable {
    case works
    case notSetUp
    case broken
    case looking

    var word: LocalizedStringResource {
        switch self {
        case .works: "Works"
        case .notSetUp: "Not Set Up"
        case .broken: "No Answer"
        case .looking: "Looking for It"
        }
    }
}
