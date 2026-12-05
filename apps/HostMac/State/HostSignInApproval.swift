import Foundation
import NetworkAdapters
import TransportCore

struct SignInApprovalRequest: Equatable, Sendable {
    let sessionID: UUID
    let transportKind: PeerTransportKind
    let clientName: String
    let hostName: String
    let urlText: String
}

struct SignInApprovalPrompt: Equatable, Identifiable, Sendable {
    let id: UUID
    let sessionID: UUID
    let clientName: String
    let hostName: String
    let urlText: String
}

struct HostSignInApproval: Equatable, Sendable {
    static let promptLifetime = Duration.seconds(10 * 60)

    private(set) var prompt: SignInApprovalPrompt?

    mutating func receive(_ request: SignInApprovalRequest, promptID: UUID) {
        prompt = nil
        guard isLANSession(request.transportKind), case .success = checkSignInApprovalURL(request.urlText) else {
            return
        }
        prompt = SignInApprovalPrompt(
            id: promptID,
            sessionID: request.sessionID,
            clientName: onOneLine(request.clientName),
            hostName: request.hostName,
            urlText: request.urlText
        )
    }

    mutating func click(promptID: UUID) -> TailnetApprovalURL? {
        guard let shown = prompt, shown.id == promptID else {
            return nil
        }
        prompt = nil
        switch checkSignInApprovalURL(shown.urlText) {
        case let .success(url):
            return url
        case .failure:
            return nil
        }
    }

    mutating func close(promptID: UUID) {
        if prompt?.id == promptID {
            prompt = nil
        }
    }

    mutating func endSession(_ sessionID: UUID) {
        if prompt?.sessionID == sessionID {
            prompt = nil
        }
    }

    private func onOneLine(_ name: String) -> String {
        let breaking = CharacterSet.controlCharacters.union(.newlines)
        return String(String.UnicodeScalarView(name.unicodeScalars.map { breaking.contains($0) ? " " : $0 }))
    }

    private func isLANSession(_ transportKind: PeerTransportKind) -> Bool {
        switch transportKind {
        case .localNetwork:
            true
        case .tailscaleDirect, .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            false
        }
    }
}
