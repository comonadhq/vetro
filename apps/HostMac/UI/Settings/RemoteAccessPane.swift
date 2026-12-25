import AppKit
import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct RemoteAccessPane: View {
    let controller: HostSessionController

    var body: some View {
        KitPage {
            sections
        }
        .onAppear {
            NSApplication.shared.activate()
        }
        .task {
            await controller.remoteSetupDidOpen()
        }
        .onDisappear {
            Task { await controller.remoteSetupDidClose() }
        }
    }

    @ViewBuilder
    var sections: some View {
        HostingCard(controller: controller)
        let node = controller.remoteSetup.nodeState.runningNode
        remoteAddressCard(node.map(remoteAddress))
        TailnetGroup(controller: controller)
        AccessGroup(controller: controller, loginName: node?.account.loginName)
        if node != nil, let status = controller.remoteSetup.runningStatus {
            ConnectionGroup(rows: remoteSetupConnectionRows(from: status))
        }
        HostCloudflareSectionView(controller: controller)
        Text("Vetro is not made by Tailscale or Cloudflare.")
            .font(.footnote)
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func remoteAddressCard(_ address: String?) -> some View {
        KitCard {
            KitRow(
                title: HostFunction.copyAddress.title,
                subtitle: address ?? controller.remoteSetupNextStep,
                isSubtitleMonospaced: address != nil
            ) {
                if let address {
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
            }
        }
        .home(.copyAddress)
        if address != nil, let line = controller.remoteSetupNodeNameLine {
            KitFooter(text: line)
        }
    }

    private func remoteAddress(of node: TailnetSelf) -> String {
        if case let .tailnet(route) = controller.tailscaleRoute {
            return route.magicDNSName
        }
        return "\(node.nodeName.rawValue).\(node.account.magicDNSSuffix)"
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
                    Button("Stop Sharing", role: .destructive) {
                        Task { await controller.turnSharingOff() }
                    }
                    .buttonStyle(.kit(.destructive))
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

struct AccessGroup: View {
    @Bindable var controller: HostSessionController
    let loginName: String?

    var body: some View {
        KitSectionHeader(title: "Access")
        KitCard {
            if let loginName {
                KitRow(title: "Your account", subtitle: "Devices signed in as \(loginName) can connect.")
            }
            KitRow(
                title: HostFunction.allowOthers.title,
                subtitle: controller.remoteSetupNextStep ?? HostFunction.allowOthers.sentence
            ) {
                Toggle(
                    HostFunction.allowOthers.title,
                    isOn: Binding(
                        get: { controller.allowsOtherTailnetPeers },
                        set: { allows in Task { await controller.setAllowsOtherTailnetPeers(allows) } }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(loginName == nil)
            }
            .home(.allowOthers)
            if loginName == nil {
                EmptyView()
            } else if controller.allowsOtherTailnetPeers {
                otherPeersPolicyEditor
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
            } else if controller.isTailscalePolicySyncPending || controller.tailscalePeerPolicy != nil {
                policyStatusLine
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
            }
        }
    }

    private var otherPeersPolicyEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(
                "Who else",
                selection: Binding(
                    get: { controller.tailscalePolicyMode },
                    set: { nextMode in Task { await controller.selectTailscalePolicyMode(nextMode) } }
                )
            ) {
                ForEach(TailscalePeerPolicyMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if controller.tailscalePolicyMode != .anyPeer {
                HStack(spacing: 8) {
                    TextField(
                        controller.tailscalePolicyMode == .allowedLogins
                            ? "user@example.com, ..."
                            : "tag:personal, ...",
                        text: $controller.tailscalePolicyFilterText
                    )
                    .textFieldStyle(.roundedBorder)
                    Button("Apply") {
                        Task {
                            await controller.applyTailscalePeerPolicyDraft(
                                mode: controller.tailscalePolicyMode,
                                filterText: controller.tailscalePolicyFilterText
                            )
                        }
                    }
                    .buttonStyle(.kit())
                    .disabled(!controller.canApplyTailscalePeerPolicyDraft)
                }
            }
            policyStatusLine
        }
    }

    private var policyStatusLine: some View {
        Text(controller.tailscalePolicyStatusLine)
            .font(.footnote)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ConnectionGroup: View {
    let rows: [RemoteSetupRow]

    var body: some View {
        KitSectionHeader(title: "Connection")
        KitCard {
            ForEach(rows, id: \.title) { row in
                KitValueRow(title: row.title, value: row.value)
            }
        }
    }
}
