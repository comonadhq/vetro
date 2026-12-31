import SwiftUI

private let palette = KitPalette.standard

enum CloudflareSetupPage: Identifiable, Sendable {
    case choose
    case token
    case protect

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .choose: "Set Up Cloudflare"
        case .token: "Use a Tunnel Token"
        case .protect: "Protect It"
        }
    }
}

struct CloudflareSetupSheet: View {
    @Bindable var controller: HostSessionController
    @State var page: CloudflareSetupPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(page.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            if let message = controller.errorMessage(in: .tunnel) {
                KitErrorText(text: message)
            }
            switch page {
            case .choose: choices
            case .token: tokenForm
            case .protect: protectionForm
            }
            HStack {
                if page == .token {
                    Button("Back") { page = .choose }
                        .buttonStyle(.kit())
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(palette.canvas.color)
    }

    private var text: String {
        switch page {
        case .choose:
            "\(HostFunction.cloudflareTunnel.sentence) Vetro keeps no Cloudflare password."
        case .token:
            "Copy the address and the token of your tunnel from Cloudflare."
        case .protect:
            "Create an Access app for \(controller.cloudflareState.namedHostname) in Cloudflare. "
                + "Then paste its values here."
        }
    }

    private var choices: some View {
        KitCard {
            KitRow(title: "Use your own domain", subtitle: "Vetro makes the tunnel after your sign-in.") {
                Button("Sign in to Cloudflare") {
                    Task { await controller.signInToCloudflare() }
                    dismiss()
                }
                .buttonStyle(.kit(.prominent))
                .disabled(!controller.isCloudflareSignInAvailable || !controller.canSetUpRemoteAccess)
            }
            KitRow(title: "Use a tunnel that you made", subtitle: "You need its address and its token.") {
                Button("I Have a Tunnel Token") { page = .token }
                    .buttonStyle(.kit())
                    .disabled(!controller.isHosting)
            }
            quickTunnelRow
        }
    }

    private var quickTunnelRow: some View {
        KitRow(
            title: HostFunction.quickTunnel.title,
            subtitle: controller.canSetUpRemoteAccess ? HostFunction.quickTunnel.sentence : "Start sharing first."
        ) {
            Toggle(
                HostFunction.quickTunnel.title,
                isOn: Binding(
                    get: { controller.cloudflareState.isQuickTunnelEnabled },
                    set: { enabled in
                        Task { _ = try? await controller.setQuickTunnelEnabled(enabled) }
                    }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(!controller.isHosting)
        }
        .home(.quickTunnel)
    }

    private var tokenForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Address (mac.example.com)", text: $controller.cloudflareState.namedHostname)
            SecureField("Tunnel Token", text: $controller.cloudflareState.tunnelTokenDraft)
            HStack {
                Spacer()
                Button("Start Tunnel") {
                    Task {
                        if await (try? controller.startCloudflareNamedTunnel()) != nil {
                            page = .protect
                        }
                    }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(
                    isBlank(controller.cloudflareState.namedHostname)
                        || isBlank(controller.cloudflareState.tunnelTokenDraft)
                )
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var protectionForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Open Dashboard") { controller.openCloudflareAccessDashboard() }
                .buttonStyle(.kit())
            TextField("Team Domain (team.cloudflareaccess.com)", text: $controller.cloudflareState.accessTeamDomain)
            TextField("Application Audience (AUD) Tag", text: $controller.cloudflareState.accessAudience)
            TextField(
                "Allowed Emails (optional), with commas between them",
                text: $controller.cloudflareState.accessAllowedEmails
            )
            HStack {
                Spacer()
                Button("Save Protection") {
                    Task {
                        if await (try? controller.applyCloudflareAccessPolicy()) != nil {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(
                    isBlank(controller.cloudflareState.accessTeamDomain)
                        || isBlank(controller.cloudflareState.accessAudience)
                )
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }
}
