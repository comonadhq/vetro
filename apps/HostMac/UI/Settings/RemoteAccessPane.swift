import AppKit
import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct RemoteAccessPane: View {
    let controller: HostSessionController
    @State private var cloudflarePage: CloudflareSetupPage?
    @State private var showsTailscaleOptions = false
    @Environment(\.shownHostFunction) private var shown

    var body: some View {
        KitPage {
            sections
        }
        .onAppear {
            NSApplication.shared.activate()
        }
        .onChange(of: shown.wrappedValue, initial: true) { _, function in
            show(function)
        }
        .sheet(item: $cloudflarePage) { page in
            CloudflareSetupSheet(controller: controller, page: page)
                .presentationPreventsAppTermination(false)
        }
        .followsRemoteSetup(of: controller)
    }

    @ViewBuilder
    var sections: some View {
        HostingCard(controller: controller)
        KitSectionHeader(title: "Ways to This Mac")
        WayDiagram(way: shownWay, state: hasRemoteWay || controller.isHosting ? .works : .notSetUp)
            .frame(maxWidth: .infinity)
        KitCard {
            WiFiRow(controller: controller)
            TailnetGroup(controller: controller)
            HostCloudflareSectionView(controller: controller) { cloudflarePage = $0 }
        }
        if let failure = controller.remoteSetup.signOutFailure {
            KitFooter(text: tailnetSignOutFailureLine(failure))
        }
        if let node = controller.remoteSetup.nodeState.runningNode {
            TailscaleOptions(controller: controller, node: node, isOpen: $showsTailscaleOptions)
        }
        Text("Vetro is not made by Tailscale or Cloudflare.")
            .font(.footnote)
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: .infinity)
    }

    private var shownWay: MacWay {
        guard hasRemoteWay else {
            return .wifi
        }
        return controller.tailscaleSignInStage == .ready ? .tailscale : .cloudflare
    }

    private var hasRemoteWay: Bool {
        controller.tailscaleSignInStage == .ready || controller.cloudflareState.activeRoute != nil
    }

    private func show(_ function: HostFunction?) {
        guard let function else {
            return
        }
        if function == .quickTunnel {
            cloudflarePage = .choose
        }
        guard TailscaleOptions.functions.contains(function) else {
            return
        }
        if controller.remoteSetup.nodeState.runningNode == nil {
            shown.wrappedValue = .tailscaleAccount
        } else {
            showsTailscaleOptions = true
        }
    }
}

private struct HostingCard: View {
    let controller: HostSessionController

    var body: some View {
        KitCard {
            HStack(spacing: 12) {
                KitGlyphTile(
                    systemImage: "desktopcomputer",
                    tint: controller.sharing.wish == .on ? .green : .gray,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.hostDisplayName)
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(
                        controller.sharing.wish == .on
                            ? "Sharing is on."
                            : "Sharing is off. No phone can connect to this Mac."
                    )
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if controller.sharing.wish == .on {
                    Button("Stop Sharing") {
                        Task { await controller.turnSharingOff() }
                    }
                    .buttonStyle(.kit())
                } else {
                    Button(RemoteSetupAction.startHosting.title) {
                        Task { await controller.performRemoteSetupAction(.startHosting) }
                    }
                    .buttonStyle(.kit(.prominent))
                }
            }
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 12)
            .home(.sharing)
            if let message = controller.errorMessage(in: .hosting) {
                KitErrorText(text: message)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
            }
            ViewOnlyRow(controller: controller)
            Group {
                if controller.offersToStayAwake {
                    StayAwakeOffer(controller: controller)
                } else {
                    StayAwakeRow(controller: controller)
                }
            }
            .home(.stayAwake)
        }
    }
}

struct ViewOnlyRow: View {
    let controller: HostSessionController

    var body: some View {
        KitRow(
            title: HostFunction.viewOnly.title,
            subtitle: controller.isForcedViewOnly
                ? "Phones can only watch. Allow Accessibility in Permissions to let them control this Mac."
                : HostFunction.viewOnly.sentence
        ) {
            Toggle(
                HostFunction.viewOnly.title,
                isOn: Binding(
                    get: { controller.isViewOnly },
                    set: { next in Task { await controller.setViewOnly(next) } }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(controller.isForcedViewOnly)
        }
        .home(.viewOnly)
    }
}

private struct StayAwakeOffer: View {
    let controller: HostSessionController

    var body: some View {
        KitRow(
            title: "Keep this Mac awake while it has power?",
            subtitle: "A sleeping Mac cannot answer your phone. On a MacBook, leave the lid open."
        ) {
            HStack(spacing: 8) {
                Button("Not Now") { controller.endOfferToStayAwake() }
                Button("Keep It Awake") { controller.setStaysAwake(true) }
            }
            .buttonStyle(.kit())
        }
        .accessibilityIdentifier("host.stayAwakeOffer")
    }
}

private struct WiFiRow: View {
    let controller: HostSessionController

    private var isRefused: Bool {
        controller.sharing.localNetwork == .refused
    }

    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "wifi", tint: controller.isHosting && !isRefused ? .blue : .gray),
            title: "Wi-Fi",
            subtitle: isRefused
                ? "Your phone cannot find this Mac. Allow Local Network for Vetro for Mac."
                : "Your phone finds this Mac on the same network."
        ) {
            if isRefused {
                Button("Open Local Network") { controller.takePermissionStep(.openLocalNetwork) }
                    .buttonStyle(.kit())
            } else {
                Text(controller.isHosting ? "On" : "Off")
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
    }
}

struct TailscaleOptions: View {
    static let functions: [HostFunction] = [.macName, .copyAddress, .allowOthers]

    let controller: HostSessionController
    let node: TailnetSelf
    @Binding var isOpen: Bool

    var body: some View {
        DisclosureGroup("Tailscale Options", isExpanded: isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                KitCard {
                    TailnetNodeNameRow(
                        current: controller.tailnetNodeNameForRename ?? node.nodeName,
                        rename: { name in await controller.renameTailnetNode(to: name) }
                    )
                    .home(.macName)
                    addressRow
                }
                if let line = controller.remoteSetupNodeNameLine {
                    KitFooter(text: line)
                }
                AccessGroup(controller: controller, loginName: node.account.loginName)
                if let status = controller.remoteSetup.runningStatus {
                    KitSectionHeader(title: "Connection")
                    KitCard {
                        ForEach(remoteSetupConnectionRows(from: status), id: \.title) { row in
                            KitValueRow(title: row.title, value: row.value)
                        }
                    }
                }
            }
            .padding(.top, 10)
        }
        .font(.headline)
        .foregroundStyle(palette.textPrimary.color)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.bottom, 12)
    }

    private var isExpanded: Binding<Bool> {
        Binding(get: { isOpen || controller.allowsOtherTailnetPeers }, set: { isOpen = $0 })
    }

    private var addressRow: some View {
        KitRow(title: HostFunction.copyAddress.title, subtitle: address, isSubtitleMonospaced: true) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.kit())
            .help("Copy")
        }
        .home(.copyAddress)
    }

    private var address: String {
        if case let .tailnet(route) = controller.tailscaleRoute {
            return route.magicDNSName
        }
        return "\(node.nodeName.rawValue).\(node.account.magicDNSSuffix)"
    }
}
