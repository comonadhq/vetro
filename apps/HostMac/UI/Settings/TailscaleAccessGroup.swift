import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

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
