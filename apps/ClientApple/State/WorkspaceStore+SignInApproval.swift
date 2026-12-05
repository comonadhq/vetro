import CoreProtocol
import Foundation
import TransportCore

struct SignInApprovalOffer: Equatable, Sendable {
    let hostName: String
    let sessionToken: UUID
    let signInURL: TailnetApprovalURL

    static func current(
        connection: ClientConnectionState,
        route: TransportRoute?,
        sessionToken: UUID,
        node: TailnetNodeState
    ) -> SignInApprovalOffer? {
        guard case let .connected(hostName, _, _) = connection,
              case .localNetwork = route,
              case let .awaitingLogin(url, _) = node,
              case let .success(signInURL) = checkSignInApprovalURL(url.absoluteString)
        else {
            return nil
        }
        return SignInApprovalOffer(hostName: hostName, sessionToken: sessionToken, signInURL: signInURL)
    }
}

extension WorkspaceStore {
    var signInApprovalOffer: SignInApprovalOffer? {
        SignInApprovalOffer.current(
            connection: connectionState,
            route: activeTransportRoute,
            sessionToken: activeSessionToken,
            node: tailnetNodeState
        )
    }

    var workspaceSignInAction: TailnetJoinAction? {
        let action = tailnetPageStatus().action
        switch action {
        case .signIn, .continueSignIn, .renew:
            return action
        case .upgrade, .turnOn, .useAnotherAccount, .openAdminConsole, .signInAgain, .retry, .signOut, nil:
            return nil
        }
    }

    func sendSignInApproval(_ offer: SignInApprovalOffer) async -> Bool {
        guard signInApprovalOffer == offer else {
            return false
        }
        return await sendControlMessageChecked(.clientSignInRequest(url: offer.signInURL.url.absoluteString))
    }
}
