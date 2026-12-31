import SwiftUI

private let palette = KitPalette.standard

struct SetupWaysPage: View {
    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore

    var body: some View {
        SetupStage(title: HostSetupPage.homeAndAway.title, text: text) {
            if controller.sharing.wish == .off {
                SetupCautionLine(text: "Sharing is off, so your phone cannot connect.", action: "Start Sharing") {
                    Task { await controller.performRemoteSetupAction(.startHosting) }
                }
            }
            if controller.sharing.localNetwork == .refused {
                SetupCautionLine(
                    text: "Your phone cannot find this Mac on Wi-Fi. Allow Local Network for Vetro for Mac.",
                    action: "Open Local Network"
                ) {
                    controller.takePermissionStep(.openLocalNetwork)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                SetupWayCard(
                    way: .wifi,
                    title: "At home: Wi-Fi",
                    isReady: isHomeReady,
                    text: "Your phone finds this Mac on your own network. Nothing to set up."
                ) {
                    EmptyView()
                }
                SetupWayCard(
                    way: .tailscale,
                    title: "Away: Tailscale",
                    isReady: stage == .ready,
                    text: "A private line between your own devices. You need an account, but not their app. "
                        + "Your Mac must be awake."
                ) {
                    TailscaleSignInLine(stage: stage)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            KitCard {
                signInRow
                StayAwakeRow(controller: controller)
            }
        } quiet: {
            VStack(alignment: .leading, spacing: 2) {
                if let action = controller.tailscaleSignInAction {
                    Button(action.title) { perform(action) }
                        .buttonStyle(.setupQuiet)
                        .disabled(!controller.canPerformInSetup(action))
                }
                Text(TailscaleSignInControls.notMadeLine)
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary.color)
            }
        } primary: {
            Label("Vetro stays in the menu bar.", systemImage: "menubar.arrow.up.rectangle")
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
            Button("Done") {
                Task { await controller.finishSetup(with: lifecycleStore) }
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
        }
        .followsRemoteSetup(of: controller)
    }

    private var isHomeReady: Bool {
        controller.sharing.wish != .off && controller.sharing.localNetwork != .refused
    }

    private var stage: TailscaleSignInStage {
        controller.tailscaleSignInStage
    }

    private var text: String {
        guard !controller.setupFacts.hasSession, !controller.sharing.setup.hasPracticed,
              let phone = controller.newestPhoneName
        else {
            return "Your phone can reach this Mac in two ways."
        }
        return "\(phone) is paired. Finish on your phone, and this Mac opens there. "
            + "Your phone can reach this Mac in two ways."
    }

    @ViewBuilder private var signInRow: some View {
        if controller.sharing.setup.isLoginItemRefused, !lifecycleStore.isLaunchAtStartupEnabled {
            KitRow(
                glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                title: "macOS has turned this off.",
                subtitle: "Allow Vetro for Mac in Login Items, so it opens after a restart."
            ) {
                Button("Open Login Items") { controller.takePermissionStep(.openLoginItems) }
                    .buttonStyle(.kit())
            }
        } else {
            KitRow(
                title: "Open Vetro When I Sign In",
                subtitle: "After a restart, sign in at this Mac once. Then your phone can connect again."
            ) {
                Toggle("Open Vetro When I Sign In", isOn: Binding(
                    get: { controller.sharing.setup.startsAtSignIn },
                    set: { startsAtSignIn in
                        controller.sharing.setup.startsAtSignIn = startsAtSignIn
                        controller.sharing.setup.hasActedOnWays = true
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
    }

    private func perform(_ action: RemoteSetupAction) {
        Task {
            if action == .signIn {
                await controller.signInFromSetup()
            } else {
                await controller.performRemoteSetupAction(action)
            }
        }
    }
}

struct StayAwakeRow: View {
    let controller: HostSessionController

    var body: some View {
        KitRow(title: HostFunction.stayAwake.title, subtitle: HostFunction.stayAwake.sentence) {
            Toggle(
                HostFunction.stayAwake.title,
                isOn: Binding(
                    get: { controller.sharing.staysAwake },
                    set: { controller.setStaysAwake($0) }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
        }
    }
}

private struct SetupWayCard<Extra: View>: View {
    let way: MacWay
    let title: String
    let isReady: Bool
    let text: String
    @ViewBuilder let extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WayDiagram(way: way, state: isReady ? .works : .notSetUp)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                if isReady {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.textReady.color)
                        .accessibilityLabel("Ready")
                }
            }
            Text(text)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            extra
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
