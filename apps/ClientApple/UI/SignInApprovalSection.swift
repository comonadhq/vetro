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
        Section {
            switch status {
            case .ready:
                Button(action: send) {
                    Label("Approve on \(offer.hostName)", systemImage: "desktopcomputer")
                }
                .disabled(isSending)
            case .sent:
                Label("Sent to \(offer.hostName)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Send Again", action: send)
                    .disabled(isSending)
            case .failed:
                Label("\(offer.hostName) did not get the request.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Try Again", action: send)
                    .disabled(isSending)
            }
        } footer: {
            switch status {
            case .ready, .failed:
                Text("\(offer.hostName) asks you to click Open Sign-In Page. Then sign-in finishes in its browser.")
            case .sent:
                Text("Click Open Sign-In Page on \(offer.hostName). This sheet closes after sign-in.")
            }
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
