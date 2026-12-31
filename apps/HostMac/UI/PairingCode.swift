import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct PairingCodeRequest: Equatable {
    var mode: PairingChannelMode?
    var turn: UInt64 = 0
    var isMaking = true
    var failure: String?

    mutating func show(_ mode: PairingChannelMode) {
        self.mode = mode
        turn &+= 1
        failure = nil
    }

    static func failureLine(for error: any Error) -> String {
        if case TransportError.noAvailableRoutes = error {
            return "This Mac has no network that a phone can reach. Connect it to Wi-Fi."
        }
        return "Vetro could not make a code. Close this window, then open it again."
    }
}

private struct PairingCodeWork: ViewModifier {
    let controller: HostSessionController
    @Binding var request: PairingCodeRequest

    func body(content: Content) -> some View {
        content
            .task(id: key) {
                request.isMaking = true
                request.failure = nil
                do {
                    try await controller.keepPairingOfferFresh(preferredMode: request.mode)
                } catch {
                    if !Task.isCancelled {
                        request.failure = PairingCodeRequest.failureLine(for: error)
                    }
                }
                if !Task.isCancelled {
                    request.isMaking = false
                }
            }
            .task {
                await controller.beginSharingSetupWork(.pairing)
            }
            .onChange(of: controller.activePairingOffer?.ticket.offerID) {
                if controller.activePairingOffer != nil {
                    request.failure = nil
                }
            }
            .onDisappear {
                controller.dismissPairingOffer()
            }
    }

    private var key: String {
        [
            "\(controller.isHosting)",
            "\(controller.sharing.hasNetwork)",
            "\(controller.pairingOfferRenewalCount)",
            controller.busyPairingLine == nil ? "free" : "busy",
            request.mode.map(String.init(describing:)) ?? "initial",
            "\(request.turn)",
            controller.activePairingOffer?.manualCodeCheck == .denied ? "denied" : "open",
            controller.cloudflareState.activeRoute?.canonicalString ?? "no-tunnel"
        ].joined(separator: "-")
    }
}

extension View {
    func keepsPairingCode(of controller: HostSessionController, request: Binding<PairingCodeRequest>) -> some View {
        modifier(PairingCodeWork(controller: controller, request: request))
    }
}

extension HostSessionController {
    var pairingProgressLine: String {
        pendingPairingApprovals.isEmpty ? "Your phone is pairing…" : "Your phone waits for your answer."
    }
}

func pairingReachLine(for routes: [TransportRoute]) -> String {
    let isAway = routes.contains { route in
        switch route {
        case .localNetwork: false
        case .tailnet, .cloudflareNamedTunnel, .cloudflareQuickTunnel: true
        }
    }
    let here = "Keep your phone on the same Wi-Fi as this Mac."
    return isAway ? "\(here) After you sign in on your phone, it also works away." : here
}

enum PairingHelp: CaseIterable, Identifiable {
    case otherNetwork
    case noApp
    case noCamera

    var id: Self {
        self
    }

    var question: String {
        switch self {
        case .otherNetwork: "Not on the same Wi-Fi?"
        case .noApp: "No Vetro on your phone yet?"
        case .noCamera: "No camera?"
        }
    }
}

struct PairingCodeColumns: View {
    static let phoneAppAddress = "https://vetro.comonad.co.uk"
    static let quietTime: Duration = .seconds(60)

    let controller: HostSessionController
    @Binding var request: PairingCodeRequest
    var networkQuestion: String?
    @State private var help: PairingHelp?
    @State private var hasWaitedLong = false

    private var offer: ActivePairingOffer? {
        controller.isHosting && controller.shownDevices.isReadable ? controller.activePairingOffer : nil
    }

    private var showsManualDetails: Bool {
        (request.mode ?? offer?.mode) == .manualDetails
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let failure = request.failure {
                KitErrorText(text: failure)
            }
            networkCaution
            PairingApprovalCard(approvals: controller.pendingPairingApprovals, controller: controller)
            if showsManualDetails {
                PairingManualDetails(controller: controller, offer: offer) { request.show(.qrCode) }
            } else {
                HStack(alignment: .top, spacing: 24) {
                    tile
                    VStack(alignment: .leading, spacing: 14) {
                        lines
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .task {
            try? await Task.sleep(for: Self.quietTime)
            hasWaitedLong = !Task.isCancelled
        }
    }

    @ViewBuilder private var networkCaution: some View {
        if !controller.sharing.hasNetwork {
            SetupCautionLine(text: "Connect this Mac to Wi-Fi first.", action: "Open Network Settings") {
                controller.takePermissionStep(.openNetworkSettings)
            }
        } else if controller.sharing.localNetwork == .refused {
            SetupCautionLine(
                text: "Your phone cannot find this Mac on this network. Allow Local Network for Vetro for Mac.",
                action: "Open Local Network"
            ) {
                controller.takePermissionStep(.openLocalNetwork)
            }
        }
    }

    @ViewBuilder private var tile: some View {
        if help == .noApp, offer?.isUsed != true {
            PairingCodeTile(qrURI: Self.phoneAppAddress, label: "Code for the page of Vetro")
        } else if let networkQuestion {
            PairingTileFrame { Text(networkQuestion).foregroundStyle(palette.textSecondary.color) }
        } else if let offer, offer.isUsed {
            PairingTileFrame {
                PairingReticle(side: 96)
                Text(controller.pairingProgressLine)
                    .foregroundStyle(palette.textPrimary.color)
            }
        } else if let offer, offer.mode == .qrCode {
            PairingCodeTile(qrURI: offer.qrURI)
                .id(offer.ticket.offerID)
                .transition(.opacity.animation(.easeOut(duration: 0.2)))
        } else if request.isMaking {
            PairingTileFrame { ProgressView() }
        } else {
            PairingTileFrame {
                Button("Show the Code") { request.show(.qrCode) }
                    .buttonStyle(.kit())
            }
        }
    }

    @ViewBuilder private var lines: some View {
        switch offer?.isUsed == true ? nil : help {
        case nil, .noCamera:
            SetupNumberedLines(lines: [
                "Open Vetro on your iPhone or iPad.",
                "Tap Scan the Code.",
                "Point the camera at this code."
            ])
            Text(pairingReachLine(for: offer?.advertisedRoutes ?? []))
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            if hasWaitedLong {
                Text("No phone yet? A guest network or a firewall can stop it.")
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if offer?.isUsed != true {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(PairingHelp.allCases) { topic in
                        Button(topic.question) { show(topic) }
                            .buttonStyle(.setupQuiet)
                    }
                }
            }
        case .otherNetwork:
            PairingOtherNetwork(controller: controller)
            backButton
        case .noApp:
            Text("Point the Camera app of your phone at this code. It opens the page of Vetro.")
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            backButton
        }
    }

    private var backButton: some View {
        Button("Back to the Code") { help = nil }
            .buttonStyle(.setupQuiet)
    }

    private func show(_ topic: PairingHelp) {
        switch topic {
        case .noCamera: request.show(.manualDetails)
        case .otherNetwork, .noApp: help = topic
        }
    }
}

private struct PairingTileFrame<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 14) {
            content
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(width: PairingCodeTile.outerSide, height: PairingCodeTile.outerSide)
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.panel, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

private struct PairingOtherNetwork: View {
    let controller: HostSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "Tailscale is a private line between your own devices. You need an account, but not their app. "
                    + "Sign in here, then on your phone with the same account."
            )
            .foregroundStyle(palette.textPrimary.color)
            .fixedSize(horizontal: false, vertical: true)
            TailscaleSignInControls(controller: controller)
        }
        .followsRemoteSetup(of: controller)
    }
}

private struct PairingManualDetails: View {
    let controller: HostSessionController
    let offer: ActivePairingOffer?
    let goBack: () -> Void
    @State private var showsValues = false
    @State private var hasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let offer, offer.mode == .manualDetails, !offer.isUsed {
                KitCard {
                    KitRow(
                        title: "Pairing Link",
                        subtitle: "It holds everything that your phone needs. It works one time, for 2 minutes. "
                            + "Then compare the 6 digits on both screens."
                    ) {
                        Button(hasCopied ? "Copied" : "Copy Pairing Link") {
                            controller.copyPairingLink()
                            hasCopied = true
                        }
                        .buttonStyle(.kit(.prominent))
                        .accessibilityIdentifier("host.copyPairingLink")
                    }
                }
                DisclosureGroup("Type It Instead", isExpanded: $showsValues) {
                    KitCard {
                        ForEach(offer.manualCopyableEndpoints) { endpoint in
                            copyRow(title: endpoint.title, value: endpoint.value)
                        }
                        copyRow(title: "Mac Key", value: offer.manualPublicKey)
                        copyRow(title: "One-Time Key", value: offer.manualPreSharedKey)
                    }
                    .padding(.top, 8)
                }
                .foregroundStyle(palette.textPrimary.color)
            } else if offer?.isUsed == true {
                Text(controller.pairingProgressLine)
                    .foregroundStyle(palette.textPrimary.color)
            } else {
                ProgressView()
            }
            if offer?.isUsed != true {
                Button("Back to the Code", action: goBack)
                    .buttonStyle(.setupQuiet)
            }
        }
        .onChange(of: offer?.ticket.offerID) { hasCopied = false }
    }

    private func copyRow(title: String, value: String) -> some View {
        KitRow(title: title, subtitle: value, isSubtitleMonospaced: true) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            } label: {
                Label("Copy \(title)", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.kit())
            .help("Copy")
        }
    }
}
