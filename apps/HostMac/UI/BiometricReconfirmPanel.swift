import AppKit
import Observation
import SwiftUI

@MainActor
final class BiometricReconfirmPanelController {
    private var panel: NSPanel?

    func follow(_ controller: HostSessionController) {
        let prompt = withObservationTracking {
            controller.biometricReconfirm.prompt
        } onChange: { [weak self, weak controller] in
            Task { @MainActor in
                guard let self, let controller else {
                    return
                }
                self.follow(controller)
            }
        }
        show(prompt, controller: controller)
    }

    private func show(_ prompt: BiometricReconfirmPrompt?, controller: HostSessionController) {
        guard let prompt else {
            panel?.orderOut(nil)
            return
        }
        let content = NSHostingView(rootView: BiometricReconfirmPromptView(
            prompt: prompt,
            onAllow: { [weak controller] in controller?.approveBiometricReconfirm(requestID: prompt.requestID) },
            onDeny: { [weak controller] in controller?.denyBiometricReconfirm(requestID: prompt.requestID) }
        ))
        let shown = panel ?? makePanel()
        shown.contentView = content
        shown.setContentSize(content.fittingSize)
        if let screenFrame = NSScreen.main?.visibleFrame {
            shown.setFrameOrigin(NSPoint(
                x: screenFrame.maxX - shown.frame.width - 16,
                y: screenFrame.maxY - shown.frame.height - 16
            ))
        }
        shown.orderFrontRegardless()
        panel = shown
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 210),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        made.title = "Vetro for Mac"
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.isMovableByWindowBackground = true
        made.hidesOnDeactivate = false
        made.becomesKeyOnlyIfNeeded = true
        made.level = .floating
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            made.standardWindowButton(button)?.isHidden = true
        }
        return made
    }
}

struct BiometricReconfirmPromptView: View {
    private static let palette = KitPalette.standard

    let prompt: BiometricReconfirmPrompt
    let onAllow: () -> Void
    let onDeny: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text("Vetro for Mac")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Self.palette.textSecondary.color)
            }
            HStack(alignment: .top, spacing: 12) {
                KitGlyphTile(systemImage: "person.badge.shield.checkmark.fill", tint: .blue, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(prompt.clientName) asks to confirm biometrics")
                        .font(.headline)
                        .foregroundStyle(Self.palette.textPrimary.color)
                    Text(
                        "Allow \(prompt.clientName) to use its current Face ID or Touch ID for Mac unlock, "
                            + "password fill, and approvals."
                    )
                    .font(.callout)
                    .foregroundStyle(Self.palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(KitTint.caution.color)
                Text("Remote control is paused while this window is open.")
                    .font(.caption)
                    .foregroundStyle(Self.palette.textSecondary.color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Self.palette.card.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
            HStack(spacing: 8) {
                Spacer()
                Button("Not Now", action: onDeny)
                    .buttonStyle(.kit())
                Button("Allow", action: onAllow)
                    .buttonStyle(.kit(.consent))
            }
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .background(Self.palette.canvas.color)
    }
}
