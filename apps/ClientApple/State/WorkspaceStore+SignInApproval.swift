import CoreProtocol
import Foundation
import TransportCore

struct SignInApprovalOffer: Equatable, Sendable {
    let hostName: String
    let hostPublicKeyHex: String
    let sessionToken: UUID
    let signInURL: TailnetApprovalURL

    static func current(
        connection: ClientConnectionState,
        hostPublicKeyHex: String?,
        route: TransportRoute?,
        sessionToken: UUID,
        node: TailnetNodeState
    ) -> SignInApprovalOffer? {
        guard case let .connected(hostName, _, _) = connection,
              let hostPublicKeyHex,
              case .localNetwork = route,
              case let .awaitingLogin(url, _) = node,
              case let .success(signInURL) = checkSignInApprovalURL(url.absoluteString)
        else {
            return nil
        }
        return SignInApprovalOffer(
            hostName: hostName,
            hostPublicKeyHex: hostPublicKeyHex,
            sessionToken: sessionToken,
            signInURL: signInURL
        )
    }

    func isFor(_ mac: PairedHostRecord?) -> Bool {
        mac?.publicKeyHex == hostPublicKeyHex
    }
}

extension WorkspaceStore {
    var signInApprovalOffer: SignInApprovalOffer? {
        SignInApprovalOffer.current(
            connection: connectionState,
            hostPublicKeyHex: activeConnectedHostPublicKeyHex,
            route: activeTransportRoute,
            sessionToken: activeSessionToken,
            node: tailnetNodeState
        )
    }

    func sendSignInApproval(_ offer: SignInApprovalOffer) async -> Bool {
        guard signInApprovalOffer == offer else {
            return false
        }
        return await sendControlMessageChecked(.clientSignInRequest(url: offer.signInURL.url.absoluteString))
    }
}
