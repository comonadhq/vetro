import SwiftUI

private let palette = KitPalette.standard

struct PairDeviceSheet: View {
    static let width: CGFloat = 680

    let controller: HostSessionController
    @State private var request = PairingCodeRequest()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .padding(24)
                .frame(maxWidth: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .background(palette.canvas.color)
        .keepsPairingCode(of: controller, request: $request)
    }

    private var isPaired: Bool {
        controller.hasPairedNewDevice && controller.activePairingOffer == nil
    }

    private var isInSession: Bool {
        controller.busyPairingLine != nil
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            if let instruction {
                Text(instruction)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var title: String {
        guard isPaired else {
            return "Pair Device"
        }
        return isInSession
            ? "Try it from your phone"
            : "\(controller.newestPhoneName ?? "Your Device") Is Paired"
    }

    private var instruction: String? {
        guard !isPaired else {
            return isInSession
                ? "Your Mac is on your phone now. Vetro does not keep this text."
                : "Finish on your phone. Your Mac opens there next."
        }
        guard controller.shownDevices.isReadable else {
            return controller.shownDevices == .unread
                ? controller.emptyDevicesLine
                : "This Mac cannot pair a device now."
        }
        return isInSession ? "This Mac shows no code while a device controls it." : nil
    }

    @ViewBuilder private var content: some View {
        if !controller.isHosting {
            startSharing
        } else if isPaired {
            if isInSession {
                PairingPracticeField()
            } else {
                PairingReticle(side: 120)
            }
        } else {
            VStack(spacing: 16) {
                MissingPermissionCard(controller: controller)
                switch controller.shownDevices {
                case .loaded where isInSession: busy
                case .loaded: PairingCodeColumns(controller: controller, request: $request)
                case .unread: ProgressView()
                case .unreadable, .savedByANewerVersion, .keyMissing: KitErrorText(text: controller.emptyDevicesLine)
                }
            }
        }
    }

    private var startSharing: some View {
        VStack(spacing: 12) {
            if let message = controller.errorMessage(in: .hosting) {
                KitErrorText(text: message)
            }
            if !controller.hasUnusableKey {
                Text("Start sharing to show the pairing code.")
                    .foregroundStyle(palette.textSecondary.color)
                Button(RemoteSetupAction.startHosting.title) {
                    Task { await controller.performRemoteSetupAction(.startHosting) }
                }
                .buttonStyle(.kit(.prominent))
            }
        }
    }

    @ViewBuilder private var busy: some View {
        if let line = controller.busyPairingLine {
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: "iphone", tint: .caution), title: line)
            }
            .accessibilityIdentifier("host.busyPairing")
            Button("End Session") {
                Task { await controller.endSessionToPair() }
            }
            .buttonStyle(.kit(.prominent))
            .accessibilityIdentifier("host.endSessionToPair")
        }
    }

    private var asksForConsent: Bool {
        !controller.pendingPairingApprovals.isEmpty
    }

    private var footer: some View {
        HStack {
            if isPaired, !isInSession {
                Button("Pair Another Device") {
                    request.show(.qrCode)
                    controller.pairAnotherDevice()
                }
                .buttonStyle(.kit())
            }
            Spacer()
            Button(isPaired ? "Done" : "Close") {
                controller.dismissPairingOffer()
                dismiss()
            }
            .buttonStyle(.kit(isPaired && !isInSession && !asksForConsent ? .prominent : .standard))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}
