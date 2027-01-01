import SwiftUI

struct SignInApprovalSection: View {
    private enum SendResult: Equatable {
        case sent(SignInApprovalOffer)
        case failed(SignInApprovalOffer)
    }

    private enum Status {
        case ready
        case sent
        case failed
    }

    let store: WorkspaceStore
    let offer: SignInApprovalOffer
    let isForChosenMac: Bool
    @State private var result: SendResult?
    @State private var isSending = false

    private var status: Status {
        switch result {
        case .sent(offer):
            .sent
        case .failed(offer):
            .failed
        case .sent, .failed, nil:
            .ready
        }
    }

    var body: some View {
        KitSection(footer: footer) {
            switch status {
            case .ready where !isForChosenMac:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
                    title: "\(offer.hostName) can open the sign-in page for you."
                )
                KitActionRow(title: "Approve on \(offer.hostName)", action: send)
                    .disabled(isSending)
            case .ready, .sent:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
                    title: "Now click Open Sign-In Page on \(offer.hostName)"
                )
                KitActionRow(title: "Send Again", action: send)
                    .disabled(isSending)
            case .failed:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "\(offer.hostName) did not get the request."
                )
                KitActionRow(title: "Try Again", action: send)
                    .disabled(isSending)
            }
        }
        .task(id: offer) {
            if status == .ready, isForChosenMac { send() }
        }
    }

    private var footer: LocalizedStringResource {
        switch status {
        case .ready where !isForChosenMac:
            "\(offer.hostName) asks you to click Open Sign-In Page. Then sign-in finishes in its browser."
        case .ready, .sent, .failed:
            "The sign-in finishes in the browser of \(offer.hostName). You type no password here."
        }
    }

    private func send() {
        isSending = true
        let sent = offer
        Task {
            let didSend = await store.sendSignInApproval(sent)
            result = didSend ? .sent(sent) : .failed(sent)
            isSending = false
        }
    }
}
