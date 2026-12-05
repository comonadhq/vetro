import Foundation

extension HostSessionController {
    func receiveSignInRequest(url: String, sessionID: UUID) {
        guard let peerKey = activePeerPublicKey?.hexString,
              let pairing = pairedPeers.first(where: { $0.publicKeyHex == peerKey })
        else {
            return
        }
        let promptID = UUID()
        signInApproval.receive(
            SignInApprovalRequest(
                sessionID: sessionID,
                transportKind: activeTransportKind,
                clientName: pairing.name,
                hostName: hostDisplayName,
                urlText: url
            ),
            promptID: promptID
        )
        signInApprovalExpiry?.cancel()
        signInApprovalExpiry = nil
        guard signInApproval.prompt?.id == promptID else {
            return
        }
        let clock = remoteSetupClock
        signInApprovalExpiry = Task { @MainActor [weak self] in
            guard await (try? clock.sleep(for: HostSignInApproval.promptLifetime)) != nil else {
                return
            }
            self?.dismissSignInApproval(promptID: promptID)
        }
    }

    func openSignInApproval(promptID: UUID) {
        let url = signInApproval.click(promptID: promptID)
        stopSignInApprovalExpiryWhenClosed()
        if let url {
            openURL(url.url)
        }
    }

    func dismissSignInApproval(promptID: UUID) {
        signInApproval.close(promptID: promptID)
        stopSignInApprovalExpiryWhenClosed()
    }

    func endSignInApproval(of sessionID: UUID?) {
        guard let sessionID else {
            return
        }
        signInApproval.endSession(sessionID)
        stopSignInApprovalExpiryWhenClosed()
    }

    private func stopSignInApprovalExpiryWhenClosed() {
        guard signInApproval.prompt == nil else {
            return
        }
        signInApprovalExpiry?.cancel()
        signInApprovalExpiry = nil
    }
}
