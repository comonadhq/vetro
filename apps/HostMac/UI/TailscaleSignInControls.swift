import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum TailscaleSignInStage: Equatable, Sendable {
    case signedOut
    case expired
    case working(String)
    case failed(String)
    case waitsForTheOwner
    case ready
}

func tailscaleSignInStage(for state: TailnetNodeState, openedSignInURL: URL?) -> TailscaleSignInStage {
    switch state {
    case let .awaitingLogin(signInURL, _) where signInURL == openedSignInURL: .working("Finish in your browser.")
    case .starting: .working("Contacting Tailscale…")
    case .stopped, .signedOut(.notSignedIn), .awaitingLogin(_, reason: .notSignedIn): .signedOut
    case .signedOut(.keyExpired), .awaitingLogin(_, reason: .keyExpired): .expired
    case .awaitingApproval: .waitsForTheOwner
    case .running: .ready
    case .failed(.controlUnreachable): .failed("Vetro cannot reach Tailscale. Check the internet connection.")
    case .failed(.stateUnreadable): .failed("Vetro cannot read its Tailscale sign-in.")
    case .failed(.library): .failed("Tailscale stopped on this Mac.")
    }
}

extension HostSessionController {
    var tailscaleSignInStage: TailscaleSignInStage {
        VetroHost.tailscaleSignInStage(for: remoteSetup.nodeState, openedSignInURL: remoteSetup.openedSignInURL)
    }

    var tailscaleSignInAction: RemoteSetupAction? {
        switch tailscaleSignInStage {
        case .signedOut: .signIn
        case .expired: .renew
        case .working: .cancel
        case .failed: remoteSetup.nodeState == .failed(.stateUnreadable) ? .signInAgain : .retry
        case .waitsForTheOwner: .openAdminConsole
        case .ready: nil
        }
    }
}

struct TailscaleSignInLine: View {
    let stage: TailscaleSignInStage

    var body: some View {
        switch stage {
        case .signedOut:
            EmptyView()
        case .expired:
            line("Your sign-in ended.", systemImage: "clock.badge.exclamationmark", ink: palette.textCaution.color)
        case let .working(text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text).foregroundStyle(palette.textSecondary.color)
            }
            .accessibilityElement(children: .combine)
        case let .failed(text):
            line(text, systemImage: "exclamationmark.triangle.fill", ink: palette.textCaution.color)
        case .waitsForTheOwner:
            line(
                "The owner of your Tailscale network must allow this Mac.",
                systemImage: "hourglass",
                ink: palette.textSecondary.color
            )
        case .ready:
            line(
                "Ready on this Mac. Now sign in on your phone.",
                systemImage: "checkmark.circle.fill",
                ink: palette.textReady.color
            )
        }
    }

    private func line(_ text: String, systemImage: String, ink: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(ink).accessibilityHidden(true)
            Text(text)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TailscaleSignInControls: View {
    static let notMadeLine = "Vetro is not made by Tailscale."

    let controller: HostSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TailscaleSignInLine(stage: controller.tailscaleSignInStage)
            if let action = controller.tailscaleSignInAction {
                Button(action.title) {
                    Task { await controller.performRemoteSetupAction(action) }
                }
                .buttonStyle(.kit())
                .disabled(!controller.isTailnetAvailable)
            }
            Text(Self.notMadeLine)
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
        }
    }
}

private struct RemoteSetupFollow: ViewModifier {
    let controller: HostSessionController

    func body(content: Content) -> some View {
        content
            .task { await controller.remoteSetupDidOpen() }
            .onDisappear {
                Task { await controller.remoteSetupDidClose() }
            }
    }
}

extension View {
    func followsRemoteSetup(of controller: HostSessionController) -> some View {
        modifier(RemoteSetupFollow(controller: controller))
    }
}
