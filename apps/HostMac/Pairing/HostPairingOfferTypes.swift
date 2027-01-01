import CoreProtocol
import Foundation
import NetworkAdapters
import TransportCore

struct ManualOfferEndpoint: Equatable, Identifiable, Sendable {
    var id: String {
        value
    }

    let title: String
    let value: String
}

struct PendingManualCodePrompt: Equatable, Sendable {
    let attemptID: UUID
    let code: String
}

enum ManualCodeCheck: Equatable, Sendable {
    case notAsked
    case awaiting(PendingManualCodePrompt)
    case approved(attemptID: UUID)
    case denied
}

struct ActivePairingOffer: Equatable, Sendable {
    let ticket: PairingTicket
    let mode: PairingChannelMode
    let qrURI: String
    let advertisedRoutes: [TransportRoute]
    let tailnetAdvert: TailnetAdvert?
    let manualHostAddress: String
    let manualPort: UInt16
    let manualPublicKey: String
    let manualPreSharedKey: String
    var manualCodeCheck: ManualCodeCheck
    var isUsed: Bool

    var pendingManualCode: PendingManualCodePrompt? {
        if case let .awaiting(prompt) = manualCodeCheck {
            prompt
        } else {
            nil
        }
    }

    var manualCopyableEndpoints: [ManualOfferEndpoint] {
        guard !advertisedRoutes.isEmpty else {
            return [ManualOfferEndpoint(title: "Address", value: "\(manualHostAddress):\(manualPort)")]
        }
        return advertisedRoutes.map { route in
            let title = switch route {
            case .localNetwork:
                "Address on This Network"
            case .tailnet:
                "Tailscale Address"
            case .cloudflareNamedTunnel:
                "Cloudflare Address"
            case .cloudflareQuickTunnel:
                "Quick Tunnel Address"
            }
            return ManualOfferEndpoint(title: title, value: route.canonicalString)
        }
    }
}

struct PendingManualSASWaiter {
    let ticketID: Data
    let attemptID: UUID
    let continuation: CheckedContinuation<Bool, Never>
}
