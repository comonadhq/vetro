import SwiftUI

private let palette = KitPalette.standard

struct HostSetupView: View {
    static let signInLine = """
    After a restart, sign in at this Mac first. Vetro cannot start before that, so a phone cannot connect while \
    the Mac waits at the sign-in screen.
    """
    static let permitLine = """
    macOS can ask you to allow Vetro for Mac. Allow it in System Settings > General > Login Items. If you do not, \
    Vetro cannot start with the Mac.
    """
    static let moveLine = "Move Vetro for Mac to the Applications folder, then open it again."

    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    let canRegister: Bool
    @Binding var route: HostSettingsRoute
    @State private var startsWithMac = true
    @State private var sharesByItself = true

    var body: some View {
        KitPage {
            HostConnectStatusView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                stepsOnThisScreen: [.openSetup],
                openRoute: { route = $0 }
            )
            VStack(spacing: 10) {
                Image(systemName: "macbook.and.iphone")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityHidden(true)
                Text("Set Up Vetro for Mac")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text("Do this one time. After that, your phone connects with no click on this Mac.")
                    .foregroundStyle(palette.textSecondary.color)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            KitCard {
                switchRow(
                    systemImage: "power",
                    tint: .green,
                    title: "Start With the Mac",
                    subtitle: "Opens Vetro after you sign in.",
                    isOn: $startsWithMac
                )
                switchRow(
                    systemImage: "iphone.radiowaves.left.and.right",
                    tint: .blue,
                    title: "Share by Itself",
                    subtitle: "Lets your paired phones connect. If you stop sharing, it stays off until you start it.",
                    isOn: $sharesByItself
                )
            }
            if controller.isHosting {
                KitCard {
                    ViewOnlyRow(controller: controller)
                }
            }
            KitFooter(text: Self.permitLine)
            KitFooter(text: Self.signInLine)
            if !canRegister {
                KitErrorText(text: Self.moveLine)
                    .padding(.horizontal, KitMetrics.rowInset)
            }
            Button("Confirm") {
                Task { route = await confirm() }
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
            .disabled(!canRegister)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }

    private func switchRow(
        systemImage: String,
        tint: KitTint,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        KitRow(glyph: KitRowGlyph(systemImage: systemImage, tint: tint), title: title, subtitle: subtitle) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func confirm() async -> HostSettingsRoute {
        await controller.confirmSetup(
            startsWithMac: startsWithMac,
            sharesByItself: sharesByItself,
            lifecycleStore: lifecycleStore
        )
    }
}

extension HostSessionController {
    func confirmSetup(
        startsWithMac: Bool,
        sharesByItself: Bool,
        lifecycleStore: HostAppLifecycleStore
    ) async -> HostSettingsRoute {
        lifecycleStore.setLaunchAtStartup(startsWithMac)
        if sharesByItself {
            saveSharingOn()
            Task { await reconcileSharing() }
        } else {
            await turnSharingOff()
        }
        if lifecycleStore.lastLifecycleError != nil {
            return HostSettingsRoute(pane: .general)
        }
        let hasNoPhone = await (try? peerStore.loadPeers())?.isEmpty ?? false
        return sharesByItself && hasNoPhone ? .pairDevice : .remoteAccess
    }
}
